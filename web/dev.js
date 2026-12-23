// Test helper: load from the console with (0,eval)(await (await fetch('/dev.js')).text())
var sleep=ms=>new Promise(r=>setTimeout(r,ms)); var textOf=e=>e.runs.map(r=>r[2]||'').join('');
var clickText=async t=>{for(let i=0;i<15;i++){const e=scene.find(e=>e.k==='s'&&textOf(e).startsWith(t)); if(e){const x=e.x+(e.runs[0][0]+4)*e.s,y=e.y-e.z*e.s/2; for(const v of [['m',x,y,false,false,false],['d','LeftButton'],['u','LeftButton']]){events.push(v); await sleep(150);} await sleep(300); return 'ok';} await sleep(200);} return 'no '+t;};
var fontOf=t=>(scene.find(e=>e.k==='s'&&textOf(e).startsWith(t))||{f:'none'}).f;
// Real pointer events at a place on the window (virtual units), for testing Edit mode.
var css=(x,y)=>{const r=canvas.getBoundingClientRect(),d=devicePixelRatio;return [r.left+X(x*GP)/d,r.top+Y((H()-y)*GP)/d];};
var ptr=(t,c,o={})=>canvas.dispatchEvent(new PointerEvent(t,{bubbles:true,pointerId:1,button:t==='pointermove'?-1:0,clientX:c[0],clientY:c[1],...o}));
canvas.setPointerCapture=()=>{};
var midOf=r=>[(r[0]+r[2])/2,(r[1]+r[3])/2];
var dragCss=async(a,dx,dy,o={})=>{ptr('pointermove',a);ptr('pointerdown',a);await sleep(120);for(let i=1;i<=6;i++){ptr('pointermove',[a[0]+dx*i/6,a[1]+dy*i/6],o);await sleep(20);}ptr('pointerup',[a[0]+dx,a[1]+dy],o);await sleep(400);};
var spot=t=>{const e=scene.find(e=>e.k==='s'&&textOf(e)===t);return css(e.x+(e.runs[0][0]+4)*e.s,e.y-e.z*e.s/2);};
