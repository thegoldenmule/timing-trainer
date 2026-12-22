// Shared painter. Light (glows, discs) is summed in floating point and dithered once, so dark
// gradients don't band; crisp shapes and type are then drawn on top with canvas 2D.
// All coordinates are full-size canvas pixels; `s` only scales drafts down.
const BG=[2,6,23],hex=h=>[1,3,5].map(i=>parseInt(h.slice(i,i+2),16));
const C={purple:'#a855f7',teal:'#14b8a6',green:'#22c55e',amber:'#fcd34d',orange:'#fb923c',red:'#ef4444',early:'#38a3f5',late:'#df7a52',text:'#f8fafc',muted:'#94a3b8',line:'#1e293b',tick:'#64748b'};
const mix=(a,b,t)=>a.map((v,i)=>v+(b[i]-v)*t),clamp=(v,a=0,b=1)=>v<a?a:v>b?b:v;
const P=hex(C.purple),T=hex(C.teal),G=hex(C.green);
const brand=t=>(t=clamp(t),t<.5?mix(P,T,t*2):mix(T,G,t*2-1));
const LUT=Array.from({length:1025},(_,i)=>brand(clamp((i/1024-.08)/.84)));
function painter(W,H,s){
  const w=Math.round(W*s),h=Math.round(H*s),cv=document.createElement('canvas');cv.width=w;cv.height=h;
  document.body.append(cv);const g=cv.getContext('2d',{colorSpace:'srgb',willReadFrequently:true /* CPU drawing: smoother curves */}),b=new Float32Array(w*h*3);
  for(let i=0;i<b.length;i++)b[i]=BG[i%3];
  const over=(i,c,a)=>{for(let k=0;k<3;k++)b[i+k]+=(c[k]-b[i+k])*a};
  const each=(x0,y0,x1,y1,f)=>{x0=Math.max(0,Math.floor(x0*s));y0=Math.max(0,Math.floor(y0*s));x1=Math.min(w,Math.ceil(x1*s));y1=Math.min(h,Math.ceil(y1*s));
    for(let y=y0;y<y1;y++)for(let x=x0;x<x1;x++)f((x+.5)/s,(y+.5)/s,(y*w+x)*3)};
  return{g,s,
    // the beat circle: body opacity `o`, halo strength `halo`, reach in px; fade(x,y) optionally erases part of it
    disc(cx,cy,r,{o=1,halo=.5,reach=r*.45,fade=()=>1}={}){const R=r+reach*6;
      each(cx-R,cy-R,cx+R,cy+R,(x,y,i)=>{const d=Math.hypot(x-cx,y-cy)-r;if(d>reach*6||(d*s>.5&&!halo))return;
        const c=LUT[Math.round(clamp((x-cx+r)/(2*r))*1024)],f=fade(x,y);
        const edge=clamp(.5-d*s),out=d>0?halo*Math.exp(-d/reach)*(1-d/(reach*6))**2:halo;
        over(i,c,f*(edge*o+(1-edge)*out))})},
    glow(cx,cy,r,col,a){const c=hex(col);each(cx-r,cy-r,cx+r,cy+r,(x,y,i)=>{const d=Math.hypot(x-cx,y-cy)/r;if(d<1)over(i,c,a*(1-d*d)**3)})},
    shade(f){each(0,0,W,H,(x,y,i)=>over(i,BG,f(x,y)))},
    flush(){let n=12345;const rnd=()=>(n=(n*1103515245+12345)&0x7fffffff)/0x7fffffff;
      const im=g.createImageData(w,h),p=im.data;
      for(let i=0,j=0;i<b.length;i+=3,j+=4){for(let k=0;k<3;k++)p[j+k]=Math.round(b[i+k]+(rnd()+rnd()-1)*.9);p[j+3]=255}
      g.putImageData(im,0,0);g.setTransform(s,0,0,s,0,0)},
    ring(cx,cy,r,{o=.6,lw=8,dash=26,duty=.5,col=C.muted,rot=0}={}){const n=Math.round(2*Math.PI*r/(dash/duty)),p=2*Math.PI*r/n;
      g.save();g.globalAlpha=o;g.strokeStyle=col;g.lineWidth=lw;g.setLineDash(duty<1?[p*duty,p*(1-duty)]:[]);g.beginPath();g.arc(cx,cy,r,rot,rot+2*Math.PI);g.stroke();g.restore()},
    line(x0,y0,x1,y1,lw,col,o=1){g.save();g.globalAlpha=o;g.strokeStyle=col;g.lineWidth=lw;g.lineCap='round';g.beginPath();g.moveTo(x0,y0);g.lineTo(x1,y1);g.stroke();g.restore()},
    dot(x,y,r,col,o=1){g.save();g.globalAlpha=o;g.fillStyle=col;g.beginPath();g.arc(x,y,r,0,7);g.fill();g.restore()},
    text(t,x,y,size,{col=C.text,align='center',to=g}={}){to.save();to.font=`900 ${size}px system-ui, BlinkMacSystemFont`;to.letterSpacing=-.03*size+'px';
      to.textAlign=align;to.fillStyle=col;to.fillText(t,x,y);const m=to.measureText(t).width;to.restore();return m},
    // soft light behind a word; call before flush() so it is dithered with the rest
    textGlow(t,x,y,size,{col,align,blur=75,a=.5}){const c=document.createElement('canvas');c.width=w;c.height=h;const o=c.getContext('2d',{willReadFrequently:true});
      o.filter=`blur(${blur*s}px)`;o.scale(s,s);this.text(t,x,y,size,{col:'#fff',align,to:o});
      const d=o.getImageData(0,0,w,h).data,k=hex(col);for(let i=0,j=3;i<b.length;i+=3,j+=4)if(d[j])over(i,k,a*d[j]/255)}
  }}
