// Compares what two pages give to Asymptote's viewer. Usage: node compare_pages.js uncompressed.html compressed.html
const fs=require("fs"),zlib=require("zlib"),vm=require("vm");

const OBJECTS=["light","material","patch","curve","pixel","sphere","disk","cylinder","tube"];

function calls(path) {
  const page=fs.readFileSync(path,"utf8").replace(/&quot;/g,'"').replace(/&amp;/g,"&"),log=[];
  const script=start => page.slice(page.indexOf(">",start)+1,page.indexOf("</script>",start));
  const context={TextDecoder,document: {asy: {Centers: []}}};
  context.window=context;
  context.document.createElement=() => ({remove() {}});
  context.document.head={append: script => vm.runInContext(script.textContent,context)};
  vm.createContext(context);
  for(const name of OBJECTS) context[name]=(...args) => {log.push([name,...args]);};
  context.triangles=(...args) => {
    const {Positions,Normals,Colors,Indices}=context;
    log.push(["triangles",...args,Positions,Normals,Colors,Indices]);
    context.Positions=context.Normals=context.Colors=context.Indices=[];
  };
  const packed=/id="objects">([^<]*)</.exec(page);
  if(packed) {
    vm.runInContext(script(page.lastIndexOf("<script>",page.indexOf("window.asyUnpack="))),context);
    context.asyUnpack(new Uint8Array(zlib.inflateSync(Buffer.from(packed[1],"base64"))));
  } else {
    vm.runInContext(script(page.lastIndexOf("<script>",page.indexOf("\ndocument.asy.canvasWidth="))),context);
  }
  return {packed: packed !== null,log: [...log,["Centers",context.document.asy.Centers]]};
}

// `tolerance` is in pixels for coordinates
function same(a,b,tolerance) {
  if(typeof a == "number" && typeof b == "number") return Math.abs(a-b) <= tolerance;
  if(Array.isArray(a) && Array.isArray(b)) return a.length == b.length && a.every((x,k) => same(x,b[k],tolerance));
  return a === b;
}

const [a,b]=process.argv.slice(2).map(calls);
const different=a.log.findIndex((x,k) => !same(x,b.log[k],x[0] == "material" ? 1e-6 : 6e-4));
if(a.packed || !b.packed || a.log.length < 100 || a.log.length != b.log.length || different >= 0) {
  console.error("The pages differ",a.packed,b.packed,a.log.length,b.log.length,JSON.stringify(a.log[different]),JSON.stringify(b.log[different]));
  process.exit(1);
}
