/* Panel de la dueña → Salón: la dueña dibuja el plano de cada sucursal y lo guarda.
   El mostrador lo ve en 3D con cada mesa en vivo. Motor y plano compartidos con la carta (panaderia/index.html). */
(function(){
'use strict';
const $=s=>document.querySelector(s);
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
let CTX=null;
const SUCS=()=>CTX?CTX.sucursales():[];
const SUC=new Proxy({},{get:(o,k)=>{const s=SUCS().find(x=>x.id===k);return s?esc(s.nombre):''}});
function salGet(id){const s=SUCS().find(x=>x.id===id);if(s&&s.salon)return salNorm(s.salon);return salStart(s)}
/* Sin plano guardado: arranca con las mesas reales de la sucursal (las que tienen QR), en filas */
function salStart(s){const L=salNorm(salDefault('')),N=(s&&s.mesas||[]).map(m=>+m.n).filter(n=>n>=1&&n<=99).sort((a,b)=>a-b).slice(0,36);if(!N.length)return L;
 const X=[-9.6,-5.8,-2,1.8,5.6,9.4],rows=Math.ceil(N.length/6);L.d=Math.min(26,Math.max(17,rows*4+6));L.counter={x:5.6,z:-L.d/2+1.1,r:0,L:10};
 L.floors=[{tables:N.map((n,i)=>({n,k:'s',x:X[i%6],z:L.d/2-2.8-Math.floor(i/6)*4,r:0})),items:[]}];return L}
function salSave(){slDirty=true;if(SL3)SL3.update();salBar()}
function salBar(){const s=SUCS().find(x=>x.id===slSuc),has=!!(s&&s.salon),st=$('#sl-st');if(!st)return;
 st.textContent=slBusy?'Guardando…':slDirty?'Tenés cambios sin guardar.':has?'Guardado. El mostrador ya ve este plano en 3D.':'Este plano todavía no está guardado: el mostrador ve las mesas en lista.';
 st.className='sl-st'+(slDirty?' dirty':'');$('#sl-save').disabled=slBusy||(!slDirty&&has);$('#sl-del').hidden=!has}
var P3COL=['#d9b48a','#c9792f','#6b3a17','#f4c24a','#e5533d'];
var SAL_KIND={r:{n:'Redonda',seats:2},s:{n:'Cuadrada',seats:4},b:{n:'Larga',seats:6},w:{n:'Contra la pared',seats:2}};
var SAL_ITEM={wall:'Pared',col:'Columna',stairs:'Escalera',plant:'Planta'},FLN=['Planta baja','Primer piso','Segundo piso'];
function salDefault(suc){const t=[],X=[-9.6,-5.8,-2,1.8,5.6,9.4];X.forEach((x,i)=>t.push({n:i+1,k:'r',x,z:5.7,r:0}));X.forEach((x,i)=>t.push({n:i+7,k:'s',x,z:1.7,r:0}));X.forEach((x,i)=>t.push({n:i+13,k:'s',x,z:-2.2,r:0}));
 t.push({n:19,k:'b',x:-9,z:-5.9,r:0},{n:20,k:'b',x:-3.6,z:-5.9,r:0});const L={w:26,d:17,cut:{c:null,w:7,d:5},glass:['s'],out:{k:null,side:'s',d:4},counter:{x:5.6,z:-7.4,r:0,L:10},door:{side:'e',p:4.5},floors:[{tables:t,items:[{t:'col',x:-.1,z:-.25,r:0}]}]};
 if(suc==='norte'){L.cut={c:'ne',w:7,d:5};L.counter={x:-1,z:-7.4,r:0,L:9};L.floors[0].tables=t.filter(x=>!(x.x>5&&x.z<-1))}
 if(suc==='centro'){L.glass=['s','e'];L.out={k:'vereda',side:'s',d:4.2};[-9,-5,-1,3].forEach((x,i)=>L.floors[0].tables.push({n:31+i,k:'r',x,z:10.7,r:0}));L.floors[0].items.push({t:'stairs',x:-12,z:-.2,r:0,L:3.2});const u=[];[-8,-4,0,4].forEach((x,i)=>u.push({n:21+i,k:'w',x,z:-7.5,r:0}));[-7,-3,1].forEach((x,i)=>u.push({n:25+i,k:'r',x,z:-1,r:0}));[-7,-3,1].forEach((x,i)=>u.push({n:28+i,k:'s',x,z:3.8,r:0}));
  L.floors.push({tables:u,items:[{t:'stairs',x:-12,z:-.2,r:0,L:3.2},{t:'wall',x:5.4,z:2.6,r:90,L:11.4},{t:'plant',x:7,z:7.6,r:0},{t:'plant',x:12.1,z:-7.6,r:0},{t:'col',x:-5,z:1.4,r:0}]})}
 return L}
function salNorm(L){L=JSON.parse(JSON.stringify(L));if(!L.floors)L.floors=[{tables:L.tables||[],items:[]}];delete L.tables;L.cut=L.cut||{c:null,w:7,d:5};L.glass=L.glass||['s'];L.out=L.out||{k:null,side:'s',d:4};L.floors.forEach(f=>{f.tables=f.tables||[];f.items=f.items||[]});return L}
function salAll(L){return L.floors.flatMap(f=>f.tables)}
function salChairs(k){return k==='w'?[[-.42,.85],[.42,.85]]:k==='r'?[[-1.15,0],[1.15,0]]:k==='s'?[[-1.2,0],[1.2,0],[0,-1.2],[0,1.2]]:[[-1.2,-1.15],[0,-1.15],[1.2,-1.15],[-1.2,1.15],[0,1.15],[1.2,1.15]]}
function salEdges(L){const W=L.w/2,D=L.d/2,c=L.cut.c,cw=Math.min(L.cut.w,L.w-4),cd=Math.min(L.cut.d,L.d-4),K=['nw','ne','se','sw'],P=[[-W,-D],[W,-D],[W,D],[-W,D]],Q=[];
 P.forEach(([x,z],i)=>{if(K[i]!==c){Q.push([x,z]);return}const sx=Math.sign(x),sz=Math.sign(z);
  if(i%2===0)Q.push([x,z-sz*cd],[x-sx*cw,z-sz*cd],[x-sx*cw,z]);else Q.push([x-sx*cw,z],[x-sx*cw,z-sz*cd],[x,z-sz*cd])});
 const eq=(a,b)=>Math.abs(a-b)<1e-6;return Q.map((a,i)=>{const b=Q[(i+1)%Q.length];let side=null;
  if(eq(a[1],-D)&&eq(b[1],-D))side='n';else if(eq(a[1],D)&&eq(b[1],D))side='s';else if(eq(a[0],W)&&eq(b[0],W))side='e';else if(eq(a[0],-W)&&eq(b[0],-W))side='w';return {a,b,side}})}
function salPoly(L){return salEdges(L).map(e=>e.a)}
function salBounds(L,pb){const W=L.w/2,D=L.d/2,B={x0:-W,x1:W,z0:-D,z1:D};if(pb&&L.out.k){const s=L.out.side,d=L.out.d;if(s==='s')B.z1+=d;if(s==='n')B.z0-=d;if(s==='e')B.x1+=d;if(s==='w')B.x0-=d}return B}
function salDoor(L){const s=L.door.side,h=s==='n'||s==='s',E=salEdges(L),e=E.find(x=>x.side===s)||E[0],ax=h?0:1,lo=Math.min(e.a[ax],e.b[ax])+1.6,hi=Math.max(e.a[ax],e.b[ax])-1.6,p=Math.max(lo,Math.min(hi,L.door.p));
 return {h,p,x:h?p:e.a[0],z:h?e.a[1]:p}}

/* motor 3D compartido (mostrador y vista previa de la dueña) */
var P3LIB={st:0,cb:[]};
function p3Lib(cb){if(window.THREE){cb(true);return}P3LIB.cb.push(cb);if(P3LIB.st)return;P3LIB.st=1;const sc=document.createElement('script');sc.src='../vendor/three.min.js';
 sc.onload=()=>P3LIB.cb.splice(0).forEach(f=>f(true));sc.onerror=()=>{P3LIB.st=0;P3LIB.cb.splice(0).forEach(f=>f(false))};document.head.appendChild(sc)}
function p3Dark(){const t=document.documentElement.dataset.theme;return t==='dark'||(t!=='light'&&matchMedia('(prefers-color-scheme: dark)').matches)}
function p3Tag(txt,bg,fg,w){const c=document.createElement('canvas');c.width=w;c.height=96;const g=c.getContext('2d');
 const draw=(t,b,f)=>{g.clearRect(0,0,w,96);g.fillStyle=b;g.beginPath();if(g.roundRect)g.roundRect(4,4,w-8,88,44);else g.rect(4,4,w-8,88);g.fill();g.fillStyle=f;g.font='900 52px Nunito,system-ui,sans-serif';g.textAlign='center';g.textBaseline='middle';g.fillText(t,w/2,52)};
 draw(txt,bg,fg);const tex=new THREE.CanvasTexture(c),sp=new THREE.Sprite(new THREE.SpriteMaterial({map:tex,depthTest:false}));sp.renderOrder=5;sp.scale.set(w/96*.9,.9,1);sp.userData.draw=(t,b,f)=>{draw(t,b,f);tex.needsUpdate=true};return sp}
function p3Make(cv,box,o){
 const R=new THREE.WebGLRenderer({canvas:cv,antialias:true,alpha:true});R.setPixelRatio(Math.min(devicePixelRatio,2));R.shadowMap.enabled=true;
 const sc=new THREE.Scene(),cam=new THREE.PerspectiveCamera(38,1,.1,300);
 sc.add(new THREE.HemisphereLight(0xfff6ea,0xb89a7a,.8));const sun=new THREE.DirectionalLight(0xfff1dc,.65);sun.position.set(-8,22,14);sun.castShadow=true;sun.shadow.mapSize.set(2048,2048);Object.assign(sun.shadow.camera,{left:-20,right:20,top:15,bottom:-15});sc.add(sun);
 const M=c=>new THREE.MeshStandardMaterial({color:c,roughness:.8});
 const mat={floor:M('#efe3d3'),wall:M('#fffaf3'),chair:M('#8a5a33')},glass=new THREE.MeshStandardMaterial({color:'#bfe3f2',transparent:true,opacity:.35,roughness:.1});
 const skin=['#f3d2b5','#e6b892','#c98f66','#a26a46'],cloth=['#5b7fa6','#8fae6b','#c75b4a','#7a5c9e','#e0a83a','#4f8f8a','#a35d7a'];
 let room=null,T={},sig='',tx=0,tz=0,th=.18,ph=.84,rad=30,base=30,user=false;
 function fit(){const w=box.clientWidth,h=box.clientHeight;if(!w||!h)return;R.setSize(w,h,false);cam.aspect=w/h;cam.updateProjectionMatrix();if(!user){rad=Math.min(140,base*Math.pow(Math.max(1,1.95/(w/h)),.62));ph=w<600?.72:.84}}
 function build(){const V=o.lay(),L=V.L,F=L.floors[Math.min(V.f,L.floors.length-1)],pb=V.f===0,s=JSON.stringify(V);if(s===sig)return false;sig=s;
  if(room){sc.remove(room);room.traverse(x=>{if(x.geometry)x.geometry.dispose()})}room=new THREE.Group();sc.add(room);T={};
  const bx=(w,h,d,m,x,y,z,sh=true,par=room)=>{const b=new THREE.Mesh(new THREE.BoxGeometry(w,h,d),m);b.position.set(x,y,z);b.castShadow=sh;b.receiveShadow=true;par.add(b);return b};
  const W=L.w,D=L.d,hw=W/2,hd=D/2,WH=1.3,G=3,dr=salDoor(L),BB=salBounds(L,pb);
  {const sh=new THREE.Shape();salPoly(L).forEach(([x,z],i)=>i?sh.lineTo(x,-z):sh.moveTo(x,-z));const fl=new THREE.Mesh(new THREE.ExtrudeGeometry(sh,{depth:.2,bevelEnabled:false}),mat.floor);fl.rotation.x=-Math.PI/2;fl.position.y=-.2;fl.receiveShadow=true;room.add(fl)}
  salEdges(L).forEach(e=>{const dx=e.b[0]-e.a[0],dz=e.b[1]-e.a[1],len=Math.hypot(dx,dz),ux=dx/len,uz=dz/len,gl=e.side&&L.glass.includes(e.side);
   let segs=[[0,len]];if(pb&&e.side===L.door.side){const t=dr.h?(dr.p-e.a[0])/ux:(dr.p-e.a[1])/uz;segs=[[0,t-G/2],[t+G/2,len]]}
   segs.forEach(([a,b])=>{const l=b-a;if(l<.05)return;const m=(a+b)/2,x=e.a[0]+ux*m,z=e.a[1]+uz*m,h=gl?.5:WH,w=bx(l,h,.2,mat.wall,x,h/2,z);w.rotation.y=-Math.atan2(uz,ux);if(gl){const gg=bx(l,.8,.08,glass,x,.9,z,false);gg.rotation.y=w.rotation.y}})});
  const tag=(t,bg,fg,w,x,y,z,par=room)=>{const sp=p3Tag(t,bg,fg,w);sp.position.set(x,y,z);par.add(sp);return sp};
  if(pb)tag('Entrada','#e5533d','#ffffff',300,dr.h?dr.x:dr.x+(dr.x>0?-1.6:1.6),1.9,dr.h?dr.z+(dr.z>0?-1.6:1.6):dr.z);
  if(pb&&L.out.k){const o2=L.out,d=o2.d,om=M(o2.k==='patio'?'#a9c48f':'#cfcac3'),hz=o2.side==='n'||o2.side==='s',sg=o2.side==='s'||o2.side==='e'?1:-1,cx=hz?0:sg*(hw+d/2),cz=hz?sg*(hd+d/2):0;
   bx(hz?W:d,.12,hz?d:D,om,cx,-.08,cz,false);
   if(o2.k==='patio'){if(hz)bx(W,.9,.15,mat.wall,0,.45,sg*(hd+d));else bx(.15,.9,D,mat.wall,sg*(hw+d),.45,0)}
   else{const len=hz?W:D,n=Math.floor(len/4);for(let i=0;i<n;i++){const t=-len/2+2+i*4,e=sg*((hz?hd:hw)+d-.4);bx(.5,.5,.5,M('#c9792f'),hz?t:e,.25,hz?e:t)}}
   tag(o2.k==='patio'?'Patio':'Vereda','#5f8f4e','#ffffff',280,hz?hw-2.2:cx,1.6,hz?cz:hd-2.2)}
  if(pb){const C=L.counter,cg=new THREE.Group();cg.position.set(C.x,0,C.z);cg.rotation.y=-C.r*Math.PI/180;room.add(cg);
  bx(C.L,1.05,1.3,M('#6b3a17'),0,.525,0,true,cg);bx(C.L*.48,.5,1.1,glass,-C.L*.2,1.3,0,false,cg);
  [-.4,-.3,-.18,-.08].forEach((f,i)=>bx(.5,.18,.4,M(['#e3a053','#d98a3d','#f4cd6c','#e3a053'][i]),C.L*f,1.15,0,true,cg));bx(.9,.6,.7,M('#3a2414'),C.L*.32,1.35,-.05,true,cg);
  tag('Mostrador','#6b3a17','#fff7ec',360,0,2.6,0,cg)}else tag(FLN[V.f]||'Piso '+V.f,'#6b3a17','#fff7ec',380,hw-3,2.4,hd);
  const plant=(x,z)=>{bx(.7,.6,.7,M('#c9792f'),x,.3,z);const b=new THREE.Mesh(new THREE.SphereGeometry(.65,12,10),M('#5f8f4e'));b.position.set(x,1.05,z);b.castShadow=true;room.add(b)};
  F.items.forEach(it=>{const g=new THREE.Group();g.position.set(it.x,0,it.z);g.rotation.y=-(it.r||0)*Math.PI/180;room.add(g);
   if(it.t==='wall')bx(it.L,WH,.2,mat.wall,0,WH/2,0,true,g);
   else if(it.t==='col'){const c=new THREE.Mesh(new THREE.CylinderGeometry(.35,.35,2.2,16),mat.wall);c.position.y=1.1;c.castShadow=true;g.add(c)}
   else if(it.t==='plant'){room.remove(g);plant(it.x,it.z)}
   else if(it.t==='stairs'){const n=9,len=it.L||3.2;for(let i=0;i<n;i++)bx(1.4,.22*(i+1),len/n,M(i%2?'#b98a5e':'#c99a6c'),0,.11*(i+1),len/2-(i+.5)*len/n,true,g);tag(pb?'Sube':'Baja','#3a2414','#fff7ec',220,0,2.7,0,g)}});
  F.tables.forEach(t=>{const g=new THREE.Group();g.position.set(t.x,0,t.z);g.rotation.y=-(t.r||0)*Math.PI/180;room.add(g);
   const tm=M(P3COL[0]),top=new THREE.Mesh(t.k==='r'?new THREE.CylinderGeometry(.8,.8,.09,28):t.k==='s'?new THREE.BoxGeometry(1.55,.09,1.55):t.k==='w'?new THREE.BoxGeometry(1.6,.09,.95):new THREE.BoxGeometry(3.6,.09,1.5),tm);if(t.k==='w'){bx(1.7,.45,.5,M('#7a4a2a'),0,.23,-.78,true,g);bx(1.7,.6,.12,M('#7a4a2a'),0,.75,-1.02,true,g)}
   top.position.y=.78;top.castShadow=top.receiveShadow=true;top.userData.n=t.n;g.add(top);const leg=new THREE.Mesh(new THREE.CylinderGeometry(.07,.07,.76,8),M('#3a2414'));leg.position.y=.38;g.add(leg);
   const ppl=salChairs(t.k).map(([cx,cz],i)=>{bx(.62,.08,.62,mat.chair,cx,.46,cz,true,g);const a=Math.atan2(cx,cz),bk=bx(.62,.6,.08,mat.chair,cx+Math.sin(a)*.3,.78,cz+Math.cos(a)*.3,true,g);bk.rotation.y=a;
    const p=new THREE.Group(),bd=new THREE.Mesh(new THREE.CylinderGeometry(.22,.26,.62,14),M(cloth[(t.n*3+i)%cloth.length])),hd2=new THREE.Mesh(new THREE.SphereGeometry(.18,14,10),M(skin[(t.n+i)%skin.length]));
    bd.position.y=.82;hd2.position.y=1.3;bd.castShadow=hd2.castShadow=true;p.add(bd,hd2);p.position.set(cx*.92,0,cz*.92);p.visible=false;g.add(p);return p});
   const ring=new THREE.Mesh(new THREE.TorusGeometry(t.k==='b'?2.3:t.k==='s'?1.7:1.45,.07,8,48),new THREE.MeshBasicMaterial({color:'#e5533d',transparent:true}));ring.rotation.x=-Math.PI/2;ring.position.y=.06;ring.visible=false;g.add(ring);
   const tg=p3Tag(String(t.n),P3COL[0],'#3a2414',160);tg.position.set(0,2.05,0);tg.userData.n=t.n;g.add(tg);
   T[t.n]={t,top,tm,ppl,ring,tag:tg,st:-1}});
  base=30*Math.max((BB.x1-BB.x0)/26,(BB.z1-BB.z0)/17);tx=(BB.x0+BB.x1)/2;tz=(BB.z0+BB.z1)/2;fit();return true}
 function update(){build();Object.values(T).forEach(x=>{const st=o.st(x.t.n);if(st===x.st)return;x.st=st;x.tm.color.set(P3COL[st]);const n=x.t.n,k=x.t.k==='r'||x.t.k==='w'?2:x.t.k==='s'?2+(n%3):3+(n%4);
  x.ppl.forEach((p,i)=>p.visible=st>0&&i<k);x.ring.visible=st>=3;x.ring.material.color.set(P3COL[st]);x.tag.userData.draw(String(n),st?P3COL[st]:'#fffaf3',st===3||st===0?'#3a2414':'#ffffff')})}
 function theme(){const d=p3Dark();mat.floor.color.set(d?'#3a2a1e':'#efe3d3');mat.wall.color.set(d?'#5a4433':'#fffaf3');mat.chair.color.set(d?'#a8764a':'#8a5a33')}
 const pts=new Map();let moved=0;const rc=new THREE.Raycaster(),v2=new THREE.Vector2();
 const hit=e=>{const r=cv.getBoundingClientRect();v2.set((e.clientX-r.left)/r.width*2-1,-(e.clientY-r.top)/r.height*2+1);rc.setFromCamera(v2,cam);const L=[];Object.values(T).forEach(x=>L.push(x.top,x.tag));const h=rc.intersectObjects(L)[0];return h?h.object.userData.n:0};
 cv.addEventListener('pointerdown',e=>{cv.setPointerCapture(e.pointerId);pts.set(e.pointerId,[e.clientX,e.clientY]);moved=0});
 cv.addEventListener('pointermove',e=>{if(!pts.has(e.pointerId)){cv.style.cursor=hit(e)?'pointer':'grab';return}const [px,py]=pts.get(e.pointerId);moved+=Math.abs(e.clientX-px)+Math.abs(e.clientY-py);
  if(pts.size===1){th-=(e.clientX-px)*.008;ph=Math.min(1.3,Math.max(.3,ph-(e.clientY-py)*.006))}
  else{const q=[...pts].find(([k])=>k!==e.pointerId)[1],d0=Math.hypot(px-q[0],py-q[1]),d1=Math.hypot(e.clientX-q[0],e.clientY-q[1]);if(d1>0){rad=Math.min(140,Math.max(12,rad*d0/d1));user=true}}
  pts.set(e.pointerId,[e.clientX,e.clientY])});
 const up=e=>{const was=pts.has(e.pointerId)&&pts.size===1;pts.delete(e.pointerId);if(was&&moved<8&&e.type==='pointerup'){const n=hit(e);if(n)o.click(n)}};
 cv.addEventListener('pointerup',up);cv.addEventListener('pointercancel',up);
 cv.addEventListener('wheel',e=>{e.preventDefault();user=true;rad=Math.min(140,Math.max(12,rad*(1+e.deltaY*.001)))},{passive:false});
 const ro=new ResizeObserver(fit);ro.observe(box);
 const tmo=new MutationObserver(theme);tmo.observe(document.documentElement,{attributes:true,attributeFilter:['data-theme']});matchMedia('(prefers-color-scheme: dark)').addEventListener('change',theme);theme();
 const red=matchMedia('(prefers-reduced-motion: reduce)').matches;
 const loop=now=>{requestAnimationFrame(loop);if(!box.offsetParent)return;
  Object.values(T).forEach(x=>{if(x.st>=3){const k=red?1:1+.18*Math.sin(now/220);x.ring.scale.set(k,k,1);x.ring.material.opacity=red?.9:.55+.45*Math.abs(Math.sin(now/300));x.tag.position.y=2.05+(red?0:.12*Math.abs(Math.sin(now/260)))}else x.tag.position.y=2.05});
  cam.position.set(tx+rad*Math.sin(ph)*Math.sin(th),rad*Math.cos(ph),tz+rad*Math.sin(ph)*Math.cos(th)+.6);cam.lookAt(tx,0,tz+1.6*base/30);R.render(sc,cam)};
 requestAnimationFrame(loop);update();return {update}}

/* Mostrador → Mesas → Plano 3D */
var P3M=null,P3F=false,p3Fl=0;
var slSuc=null,slF=0,slSel=null,slDrag=null,slL=null,SL3=null,slDirty=false,slBusy=false;
const salFl=()=>slL.floors[slF];
function salObj(id){if(!id)return null;if(id==='c')return slF===0?slL.counter:null;if(id==='d')return null;const i=+id.slice(2);return id[0]==='t'?salFl().tables[i]:id[0]==='i'?salFl().items[i]:null}
function salClamp(){const B=salBounds(slL,slF===0),cl=(o,hx,hz)=>{o.x=Math.max(B.x0+hx,Math.min(B.x1-hx,o.x));o.z=Math.max(B.z0+hz,Math.min(B.z1-hz,o.z))};
 salFl().tables.forEach(t=>{const big=t.k==='b'?2.1:t.k==='w'?1.1:1.4,sm=t.k==='b'?1.4:t.k==='w'?1.1:1.4,v=(t.r||0)%180;cl(t,v?sm:big,v?big:sm)});
 salFl().items.forEach(it=>{const a=it.t==='wall'?it.L/2:it.t==='stairs'?.8:.4,b=it.t==='wall'?.15:it.t==='stairs'?(it.L||3.2)/2:.4,v=(it.r||0)%180;
  if(it.t==='wall'){const r=(it.r||0)*Math.PI/180,ex=Math.abs(Math.cos(r))*it.L/2+.15,ez=Math.abs(Math.sin(r))*it.L/2+.15;cl(it,Math.min(ex,(B.x1-B.x0)/2),Math.min(ez,(B.z1-B.z0)/2))}else cl(it,v?b:a,v?a:b)});
 const C=slL.counter;C.L=Math.min(C.L,(C.r%180?slL.d:slL.w)-1);const W=slL.w/2,D=slL.d/2,cx=C.r%180?.8:C.L/2,cz=C.r%180?C.L/2:.8;C.x=Math.max(-W+cx,Math.min(W-cx,C.x));C.z=Math.max(-D+cz,Math.min(D-cz,C.z));
 const c=slL.cut;if(c.c){const W=slL.w/2,D=slL.d/2,cw=Math.min(c.w,slL.w-4),cd=Math.min(c.d,slL.d-4),x0=c.c[1]==='e'?W-cw:-W,x1=x0+cw,z0=c.c[0]==='s'?D-cd:-D,z1=z0+cd,m=1.2;
  [...salFl().tables,...salFl().items].forEach(o=>{if(o.x>x0-m&&o.x<x1+m&&o.z>z0-m&&o.z<z1+m){const ox=c.c[1]==='e'?x0-m:x1+m,oz=c.c[0]==='s'?z0-m:z1+m;if(Math.abs(o.x-ox)<Math.abs(o.z-oz))o.x=ox;else o.z=oz}})}
 slL.door.p=salDoor(slL).p}
function salSvg(){const L=slL,pb=slF===0,B=salBounds(L,pb),m=1.8,svg=$('#sl-svg'),W=L.w/2,D=L.d/2;svg.setAttribute('viewBox',`${B.x0-m} ${B.z0-m} ${B.x1-B.x0+2*m} ${B.z1-B.z0+2*m}`);
 const poly=salPoly(L).map(p=>p.join(',')).join(' ');let h=`<defs><pattern id="sl-grid" width="1" height="1" patternUnits="userSpaceOnUse"><path d="M1 0H0V1" class="sg"/></pattern></defs>`;
 if(pb&&L.out.k){const o=L.out,hz=o.side==='n'||o.side==='s';h+=`<rect class="sout ${o.k}" x="${hz?-W:o.side==='e'?W:-W-o.d}" y="${hz?(o.side==='s'?D:-D-o.d):-D}" width="${hz?L.w:o.d}" height="${hz?o.d:L.d}"/><text x="${hz?W-2.2:(o.side==='e'?W+o.d/2:-W-o.d/2)}" y="${hz?(o.side==='s'?D+o.d/2:-D-o.d/2):D-1.2}" class="slb">${o.k==='patio'?'Patio':'Vereda'}</text>`}
 h+=`<polygon points="${poly}" class="sf"/><polygon points="${poly}" fill="url(#sl-grid)"/>`;
 salEdges(L).forEach(e=>{h+=`<line x1="${e.a[0]}" y1="${e.a[1]}" x2="${e.b[0]}" y2="${e.b[1]}" class="${e.side&&L.glass.includes(e.side)?'sgl':'swl'}"/>`});
 if(pb){const dr=salDoor(L);h+=`<g data-si="d" class="${slSel==='d'?'on':''}">${dr.h?`<rect x="${dr.p-1.5}" y="${dr.z-.35}" width="3" height=".7" rx=".2" class="sdr"/><text x="${dr.p}" y="${dr.z+(dr.z>0?-1:1)}">Entrada</text>`:`<rect x="${dr.x-.35}" y="${dr.p-1.5}" width=".7" height="3" rx=".2" class="sdr"/><text x="${dr.x+(dr.x>0?-1.9:1.9)}" y="${dr.p}">Entrada</text>`}</g>`;
  const C=L.counter;h+=`<g data-si="c" class="${slSel==='c'?'on':''}" transform="translate(${C.x} ${C.z}) rotate(${C.r})"><rect x="${-C.L/2}" y="-.65" width="${C.L}" height="1.3" rx=".25" class="sct"/><text class="stw">Mostrador</text></g>`}
 salFl().items.forEach((it,i)=>{const id='i:'+i,r=it.r||0;let g='';
  if(it.t==='wall')g=`<rect x="${-it.L/2}" y="-.14" width="${it.L}" height=".28" rx=".1" class="swl2"/>`;
  else if(it.t==='col')g='<circle r=".38" class="scol"/>';
  else if(it.t==='plant')g='<circle r=".62" class="spl"/>';
  else{const l=it.L||3.2;g=`<rect x="-.7" y="${-l/2}" width="1.4" height="${l}" rx=".1" class="sst"/>`+[...Array(8)].map((_,k)=>`<line x1="-.7" x2=".7" y1="${-l/2+(k+1)*l/9}" y2="${-l/2+(k+1)*l/9}" class="ssl"/>`).join('')+`<text transform="rotate(${-r})">${slF?'Baja':'Sube'}</text>`}
  h+=`<g data-si="${id}" class="${slSel===id?'on':''}" transform="translate(${it.x} ${it.z}) rotate(${r})">${g}</g>`});
 salFl().tables.forEach((t,i)=>{const id='t:'+i;h+=`<g data-si="${id}" class="${slSel===id?'on':''}" transform="translate(${t.x} ${t.z}) rotate(${t.r||0})">${t.k==='w'?'<rect x="-.85" y="-1.02" width="1.7" height=".5" rx=".12" class="sbn"/>':''}${salChairs(t.k).map(([x,z])=>`<rect x="${x-.3}" y="${z-.3}" width=".6" height=".6" rx=".12" class="sch"/>`).join('')}${t.k==='r'?'<circle r=".8" class="stb"/>':t.k==='s'?'<rect x="-.78" y="-.78" width="1.56" height="1.56" rx=".15" class="stb"/>':t.k==='w'?'<rect x="-.8" y="-.48" width="1.6" height=".95" rx=".12" class="stb"/>':'<rect x="-1.8" y="-.75" width="3.6" height="1.5" rx=".2" class="stb"/>'}<text transform="rotate(${-(t.r||0)})">${t.n}</text></g>`});
 svg.innerHTML=h}
const two=(b,t)=>{if(b.dataset.ok)return true;b.dataset.ok='1';b.textContent=t;return false};
function salSide(){const el=$('#sl-sel');
 if(!slSel){el.innerHTML='<h3>Editar</h3><p class="shint" style="margin:0">Tocá cualquier cosa del plano para moverla o cambiarla. Arrastrala para moverla.</p>';return}
 if(slSel==='d'){el.innerHTML='<h3>Entrada</h3><p class="shint" style="margin:0">Arrastrala hasta cualquier pared del salón.</p>';return}
 if(slSel==='c'){el.innerHTML=`<h3>Mostrador</h3><label class="fl" for="sl-cl">Largo</label><input type="range" id="sl-cl" min="4" max="16" step="1" value="${slL.counter.L}"><div class="sbt"><button data-sact="rot">Girar 90°</button></div>`;return}
 const o=salObj(slSel);if(!o){slSel=null;salSide();return}
 if(slSel[0]==='i'){el.innerHTML=`<h3>${SAL_ITEM[o.t]}</h3>${o.t==='wall'?`<label class="fl" for="sl-il">Largo</label><input type="range" id="sl-il" min="1" max="24" step="1" value="${o.L}">`:''}${o.t==='stairs'?'<p class="shint" style="margin:0">Poné la escalera en el mismo lugar en los dos pisos que conecta.</p>':''}<div class="sbt">${o.t==='wall'||o.t==='stairs'?`<button data-sact="rot">Girar ${o.t==='wall'?'45°':'90°'}</button>`:''}<button data-sact="del" class="sdel">Quitar</button></div>`;return}
 el.innerHTML=`<h3>Mesa ${o.n}</h3><label class="fl" for="sl-n">Número de mesa</label><input class="in" id="sl-n" type="number" inputmode="numeric" min="1" max="99" value="${o.n}"><p class="err" id="sl-err"></p><p class="fl">Forma</p><div class="seg">${Object.entries(SAL_KIND).map(([k,v])=>`<button data-sk="${k}" aria-pressed="${o.k===k}">${v.n} · ${v.seats}</button>`).join('')}</div><div class="sbt"><button data-sact="rot">Girar 90°</button><button data-sact="del" class="sdel">Quitar mesa</button></div>`}
function salForm(){const L=slL,seg=(arr,on,attr)=>arr.map(([v,t])=>`<button data-${attr}="${v}" aria-pressed="${on(v)}">${t}</button>`).join('');
 $('#sl-w').value=L.w;$('#sl-d').value=L.d;$('#sl-wv').textContent=L.w;$('#sl-dv').textContent=L.d;
 $('#sl-cut').innerHTML=seg([['','Sin recorte'],['nw','Fondo izq.'],['ne','Fondo der.'],['sw','Frente izq.'],['se','Frente der.']],v=>(L.cut.c||'')===v,'scut');
 $('#sl-cutx').innerHTML=L.cut.c?`<label class="fl" for="sl-cw">Ancho del recorte: ${L.cut.w}</label><input type="range" id="sl-cw" min="2" max="${L.w-4}" step="1" value="${L.cut.w}"><label class="fl" for="sl-cd">Fondo del recorte: ${L.cut.d}</label><input type="range" id="sl-cd" min="2" max="${L.d-4}" step="1" value="${L.cut.d}">`:'';
 $('#sl-gl').innerHTML=seg([['s','Frente'],['n','Fondo'],['w','Izquierda'],['e','Derecha']],v=>L.glass.includes(v),'sgl');
 $('#sl-out').innerHTML=seg([['','Sin parte de afuera'],['vereda','Vereda'],['patio','Patio']],v=>(L.out.k||'')===v,'sout');
 $('#sl-outx').innerHTML=L.out.k?`<p class="fl">Lado</p><div class="seg">${seg([['s','Frente'],['n','Fondo'],['w','Izquierda'],['e','Derecha']],v=>L.out.side===v,'soside')}</div><label class="fl" for="sl-od">Profundidad: ${L.out.d}</label><input type="range" id="sl-od" min="2" max="9" step=".5" value="${L.out.d}"><p class="shint" style="margin:4px 0 0;font-size:13px">Las mesas de afuera se agregan en la planta baja y se arrastran hasta ${L.out.k==='patio'?'el patio':'la vereda'}.</p>`:''}
function salFloors(){$('#sl-fl').innerHTML=slL.floors.map((f,i)=>`<button data-slf="${i}" aria-pressed="${i===slF}">${FLN[i]}</button>`).join('')+(slL.floors.length<3?'<button data-slfa>+ Agregar piso</button>':'')+(slF>0?'<button data-slfd class="sdel">Quitar este piso</button>':'')}
function salRender(){if(!slL)slL=salGet(slSuc);if(slF>=slL.floors.length)slF=0;
 $('#sl-suc').innerHTML=SUCS().map(s=>`<button data-ls="${esc(s.id)}" aria-pressed="${slSuc===s.id}">${esc(s.nombre)}</button>`).join('');$('#sl-suc').hidden=SUCS().length<2;
 salFloors();salForm();salSvg();salSide();salBar();
 if(!SL3)p3Lib(ok=>{if(SL3)return;if(!ok){$('#sl-load').textContent='No se pudo cargar la vista 3D en este dispositivo.';return}
  try{SL3=p3Make($('#sl-3d'),$('#sl-box'),{lay:()=>({L:slL||salGet(slSuc),f:slF}),st:()=>0,click:n=>{const i=salFl().tables.findIndex(t=>t.n===n);if(i>=0){slSel='t:'+i;salSide();salSvg()}}});$('#sl-load').hidden=true}catch(er){$('#sl-load').textContent='No se pudo mostrar la vista 3D en este dispositivo.'}});
 else SL3.update()}
{const svg=$('#sl-svg'),pt=e=>{const p=svg.createSVGPoint();p.x=e.clientX;p.y=e.clientY;return p.matrixTransform(svg.getScreenCTM().inverse())},sn=v=>Math.round(v*5)/5;
 svg.addEventListener('pointerdown',e=>{const g=e.target.closest('[data-si]');slSel=g?g.dataset.si:null;
  if(g){e.preventDefault();const p=pt(e),ob=salObj(slSel);slDrag={dx:ob?ob.x-p.x:0,dz:ob?ob.z-p.y:0,moved:false};svg.setPointerCapture(e.pointerId)}
  salSvg();salSide()});
 svg.addEventListener('pointermove',e=>{if(!slDrag)return;const p=pt(e);slDrag.moved=true;
  if(slSel==='d'){let best=null;salEdges(slL).filter(x=>x.side).forEach(x=>{const hz=x.side==='n'||x.side==='s',lo=Math.min(hz?x.a[0]:x.a[1],hz?x.b[0]:x.b[1]),hi=Math.max(hz?x.a[0]:x.a[1],hz?x.b[0]:x.b[1]),t=Math.max(lo,Math.min(hi,hz?p.x:p.y)),qx=hz?t:x.a[0],qz=hz?x.a[1]:t,d=Math.hypot(p.x-qx,p.y-qz);if(!best||d<best.d)best={d,side:x.side,t}});if(best)slL.door={side:best.side,p:sn(best.t)}}
  else{const ob=salObj(slSel);if(!ob)return;ob.x=sn(p.x+slDrag.dx);ob.z=sn(p.y+slDrag.dz)}
  salClamp();salSvg()});
 const end=()=>{if(slDrag&&slDrag.moved)salSave();slDrag=null};svg.addEventListener('pointerup',end);svg.addEventListener('pointercancel',end);
 const B0=()=>{const B=salBounds(slL,slF===0);return {x:(B.x0+B.x1)/2,z:(B.z0+B.z1)/2}};
 $('#p-sal').addEventListener('click',e=>{const b=e.target.closest('button');if(!b)return;const d=b.dataset;
  if(d.ls){if(slDirty&&!two(b,'Tocá de nuevo: perdés los cambios sin guardar'))return;slDirty=false;slSuc=d.ls;slL=salGet(slSuc);slF=0;slSel=null;salRender();return}
  if(d.slf){slF=+d.slf;slSel=null;salRender();return}
  if(d.slfa!==undefined){if(slL.floors.length>=3)return;slL.floors.push({tables:[],items:[]});slF=slL.floors.length-1;slSel=null;salSave(`Agregó el ${FLN[slF].toLowerCase()} en ${SUC[slSuc]}`);salRender();return}
  if(d.slfd!==undefined){if(!two(b,'Tocá de nuevo: se borran sus mesas'))return;const n=FLN[slF];slL.floors.splice(slF,1);slF=0;slSel=null;salSave(`Quitó el ${n.toLowerCase()} de ${SUC[slSuc]}`);salRender();return}
  if(d.sadd){const used=new Set(salAll(slL).map(t=>t.n));let n=1;while(used.has(n))n++;if(n>99)return;const c=B0();salFl().tables.push({n,k:d.sadd,x:c.x,z:c.z,r:0});salClamp();slSel='t:'+(salFl().tables.length-1);salSave(`Agregó la mesa ${n} (${SUC[slSuc]})`);salSvg();salSide();return}
  if(d.sitem){const c=B0();salFl().items.push({t:d.sitem,x:c.x,z:c.z,r:0,L:d.sitem==='wall'?6:3.2});salClamp();slSel='i:'+(salFl().items.length-1);salSave(`Agregó ${SAL_ITEM[d.sitem].toLowerCase()} en ${SUC[slSuc]}`);salSvg();salSide();return}
  if(d.sk){const t=salObj(slSel);if(!t)return;t.k=d.sk;salClamp();salSave(`Cambió la forma de la mesa ${t.n} (${SUC[slSuc]})`);salSvg();salSide();return}
  if(d.sact==='rot'){const o=salObj(slSel);if(!o)return;o.r=((o.r||0)+(o.t==='wall'?45:90))%(o.t==='stairs'||o.k==='w'?360:180);salClamp();salSave();salSvg();return}
  if(d.sact==='del'){const o=salObj(slSel);if(!o||!two(b,'Tocá de nuevo para quitar'))return;const arr=slSel[0]==='t'?salFl().tables:salFl().items;arr.splice(+slSel.slice(2),1);slSel=null;salSave(o.n?`Quitó la mesa ${o.n} (${SUC[slSuc]})`:`Quitó ${SAL_ITEM[o.t].toLowerCase()} (${SUC[slSuc]})`);salSvg();salSide();return}
  if(d.scut!==undefined){slL.cut.c=d.scut||null;salClamp();salSave('Cambió la forma del salón de '+SUC[slSuc]);salForm();salSvg();return}
  if(d.sgl){const g=slL.glass,i=g.indexOf(d.sgl);if(i<0)g.push(d.sgl);else g.splice(i,1);salSave('Cambió las vidrieras de '+SUC[slSuc]);salForm();salSvg();return}
  if(d.sout!==undefined){slL.out.k=d.sout||null;salClamp();salSave(d.sout?`Agregó ${d.sout==='patio'?'patio':'vereda'} en ${SUC[slSuc]}`:'Quitó la parte de afuera de '+SUC[slSuc]);salForm();salSvg();return}
  if(d.soside){slL.out.side=d.soside;salClamp();salSave();salForm();salSvg();return}
  if(b.id==='sl-reset'){if(!two(b,'Tocá de nuevo: se borra lo que dibujaste'))return;b.textContent='Empezar de nuevo con mis mesas';delete b.dataset.ok;slL=salStart(SUCS().find(x=>x.id===slSuc));slF=0;slSel=null;salSave();salRender()}});
 $('#p-sal').addEventListener('input',e=>{const t=e.target,v=+t.value;
  if(t.id==='sl-w'||t.id==='sl-d'){slL[t.id==='sl-w'?'w':'d']=v;$('#sl-wv').textContent=slL.w;$('#sl-dv').textContent=slL.d}
  else if(t.id==='sl-cw')slL.cut.w=v;else if(t.id==='sl-cd')slL.cut.d=v;else if(t.id==='sl-od')slL.out.d=v;
  else if(t.id==='sl-cl')slL.counter.L=v;else if(t.id==='sl-il'){const o=salObj(slSel);if(o)o.L=v}else return;
  salClamp();salSvg()});
 $('#p-sal').addEventListener('change',e=>{const t=e.target;
  if(['sl-w','sl-d','sl-cw','sl-cd','sl-od'].includes(t.id)){salSave(t.id==='sl-od'?'':'Cambió el tamaño del salón de '+SUC[slSuc]);salForm()}
  if(t.id==='sl-cl'||t.id==='sl-il')salSave();
  if(t.id==='sl-n'){const m=salObj(slSel),v=+t.value;if(!m)return;const err=$('#sl-err');
   if(!Number.isInteger(v)||v<1||v>99){err.textContent='Poné un número del 1 al 99.';return}
   if(v!==m.n&&salAll(slL).some(x=>x.n===v)){err.textContent=`Ya hay una mesa ${v} en esta sucursal.`;return}
   const old=m.n;m.n=v;err.textContent='';if(v!==old)salSave(`Cambió el número de la mesa ${old} a ${v} (${SUC[slSuc]})`);salSvg();salSide()}});
}

$('#sl-save').addEventListener('click',async()=>{if(slBusy||!slL)return;const ids=salAll(slL).map(t=>t.n);
 if(!ids.length){CTX.toast('Agregá al menos una mesa antes de guardar.');return}
 slBusy=true;salBar();try{const r=await CTX.rpc('pan_salon_guardar',{p_sucursal:slSuc,p_salon:slL});const s=SUCS().find(x=>x.id===slSuc);if(s)s.salon=r.salon;slDirty=false;
  const qr=new Set((s&&s.mesas||[]).map(m=>+m.n)),sin=ids.filter(n=>!qr.has(n));CTX.toast(sin.length?`Plano guardado. Ojo: ${sin.length===1?'la mesa '+sin[0]+' no tiene':'las mesas '+sin.join(', ')+' no tienen'} QR todavía.`:'Plano guardado. El mostrador ya lo ve en 3D.')}
 catch(e){CTX.toast(e.message||'No se pudo guardar. Probá de nuevo.')}finally{slBusy=false;salBar()}});
$('#sl-del').addEventListener('click',async e=>{const b=e.currentTarget;if(!two(b,'Tocá de nuevo para borrar el plano'))return;slBusy=true;salBar();
 try{await CTX.rpc('pan_salon_guardar',{p_sucursal:slSuc,p_salon:null});const s=SUCS().find(x=>x.id===slSuc);if(s)s.salon=null;slL=salGet(slSuc);slDirty=false;slF=0;slSel=null;CTX.toast('Plano borrado. El mostrador vuelve a ver las mesas en lista.')}
 catch(er){CTX.toast(er.message||'No se pudo borrar.')}finally{slBusy=false;b.textContent='Borrar el plano';delete b.dataset.ok;salRender()}});
window.addEventListener('beforeunload',e=>{if(slDirty){e.preventDefault();e.returnValue=''}});
window.PanSalon={render(ctx){CTX=ctx;const L=SUCS();if(!L.length)return;if(!L.some(s=>s.id===slSuc)){slSuc=L[0].id;slL=null;slDirty=false}if(!slDirty)slL=salGet(slSuc);salRender()},
 dirty:()=>slDirty};
})();
