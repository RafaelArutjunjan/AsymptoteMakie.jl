// Is added to a page by the tests, which open it in a browser. Uses the page like a person would, and writes what was
// seen into the page.
(async () => {
  const result={errors: []},frames=[...document.querySelectorAll(".scene")];
  const pause=ms => new Promise(done => setTimeout(done,ms));
  const watch=w => {
    w.addEventListener("error",e => result.errors.push(String(e.message)));
    w.addEventListener("unhandledrejection",e => result.errors.push(String(e.reason)));
  };
  watch(window);
  const ready=async test => {for(let k=0;k < 100 && !test();++k) await pause(50);};
  try {
    await ready(() => frames.every(f => f.contentWindow.asyRedraw));
    const view=frames[0].contentWindow,canvas=view.document.getElementById("Asymptote");
    watch(view);
    await pause(300);
    const pixels=() => canvas.getContext("2d").getImageData(0,0,canvas.width,canvas.height).data;
    // how many pixels are different, relative to all that are not white
    const difference=(a,b) => {
      let count=0,all=0;
      for(let k=0;k < a.length;k+=4) {
        const far=(p,q) => Math.max(...[0,1,2].map(i => Math.abs(p(i)-q(i)))) > 30;
        if(far(i => a[k+i],() => 255) || far(i => b[k+i],() => 255)) ++all;
        if(far(i => a[k+i],i => b[k+i])) ++count;
      }
      return all == 0 ? 0 : count/all;
    };
    const player=window.asyPlayer;
    if(player) {
      player.setPlaying(false);
      await player.go(0);
    }
    const start=pixels();
    const colored=start.filter((x,k) => k%4 == 0 && Math.max(x,start[k+1],start[k+2])-Math.min(x,start[k+1],start[k+2]) > 60).length;
    result.colored=colored/(start.length/4);
    if(player) {
      await player.go(1);
      result.next=difference(start,pixels());
      await player.go(0);
      result.back=difference(start,pixels());
    }
    const mouse=(target,type,x,y) => target.dispatchEvent(new view.MouseEvent(type,{clientX: x,clientY: y,bubbles: true}));
    const w=canvas.width/2,h=canvas.height/2;
    mouse(canvas,"mousedown",w,h);
    mouse(view.document,"mousemove",w+60,h+20);
    mouse(view.document,"mouseup",w+60,h+20);
    await pause(100);
    result.drag=difference(start,pixels());
    document.getElementById("reset").click();
    await pause(100);
    result.reset=difference(start,pixels());
    const entry=document.querySelector(".entry");
    if(entry) {
      entry.click();
      await pause(100);
      result.hide=difference(start,pixels());
      entry.click();
      await pause(100);
      result.show=difference(start,pixels());
    }
  } catch(e) {
    result.errors.push(String(e));
  }
  document.body.innerHTML="<pre id=\"result\">"+["colored","next","back","drag","reset","hide","show"].map(k => k+"="+(result[k] ?? -1)).join(" ")+
    " errors="+result.errors.length+" "+result.errors.join("; ")+"</pre>";
})();
