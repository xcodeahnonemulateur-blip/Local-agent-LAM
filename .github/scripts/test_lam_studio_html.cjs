const { chromium } = require('playwright');
const assert = require('node:assert/strict');
(async()=>{
 const b=await chromium.launch({executablePath:process.env.CHROMIUM_EXECUTABLE || undefined, args:['--no-sandbox']});
 try{
 for (const [width,height] of [[320,420],[390,690]]){
 const p=await b.newPage({viewport:{width,height},hasTouch:true,isMobile:true});
 const errors=[], external=[];
 let mainNavigations = 0;
 p.on('framenavigated', frame => { if (frame === p.mainFrame()) mainNavigations++; });
 await p.addInitScript({content:"window.testEvents = []; window.webkit = {messageHandlers:{lamStudio:{postMessage:x=>window.testEvents.push(x.type === 'ready' ? {...x, firstScreen: document.querySelector('#generic-app-view.active .lam-project-screen')?.textContent} : x)}}};"});
 p.on('pageerror', e=>errors.push(String(e)));
 p.on('request', r=>{if(/^https?:/.test(r.url())&&!r.url().startsWith('http://127.0.0.1:4187/')) external.push(r.url())});
 const layer=(id,text,to='',kind='button')=>({id,kind,text,to,x:26,y:130,w:270,h:62,font:22,color:'#6948a0'});
 const page=(id,elements)=>({id,name:'Écran '+id,w:390,h:844,bg:'#f5effa',elements});
 const data={screenID:'2',project:{name:'LAM · Maquette test', screens:[page('1',[layer('a','Page de départ')]),page('2',[layer('b','Aller au résultat','3')]),page('3',[page].map(()=>layer('c','Résultat visible','','text'))) ]}};
 await p.addInitScript({content:'window.__lamStudioInitialBase64 = '+JSON.stringify(Buffer.from(JSON.stringify(data)).toString('base64'))});
 await p.goto(process.env.LAM_TEST_URL || 'http://127.0.0.1:4187/',{waitUntil:'domcontentloaded'});
 await p.waitForFunction(()=>window.testEvents.some(x=>x.type==='ready'));
 assert.deepEqual(await p.evaluate(()=>window.testEvents.filter(x=>x.type==='ready')), [{type:'ready',firstScreen:'Aller au résultat'}]);
 await p.getByRole('button',{name:'Aller au résultat'}).click({timeout:4000});
 await p.getByText('Résultat visible',{exact:true}).waitFor();
 const frame=await p.locator('.iphone-container').boundingBox();
 assert(frame.x>=0&&frame.y>=0&&frame.x+frame.width<=width&&frame.y+frame.height<=height);
 const next=structuredClone(data); next.project.screens[2].elements[0].text='Modifié en direct';
 await p.evaluate(x=>window.lamStudioPhone.apply(x),next);
 await p.getByText('Modifié en direct',{exact:true}).waitFor();
 const latest=structuredClone(next);
 latest.project.screens[2].elements[0].text='Dernière modification';
 await p.evaluate(([next,latest])=>{
   window.lamStudioPhone.apply(next);
   window.lamStudioPhone.apply(latest);
   window.lamStudioPhone.apply(next);
 }, [next,latest]);
 assert.equal(await p.locator('#generic-app-view.active .lam-project-screen').textContent(), 'Modifié en direct');
 assert.equal(mainNavigations, 1, 'live updates may not navigate or reload');
 const session = await p.context().newCDPSession(p);
 async function home() {
   const bar = await p.locator('.iphone-screen > .home-indicator').boundingBox();
   const x = Math.round(bar.x+bar.width/2), y = Math.round(bar.y+bar.height/2);
   await session.send('Input.dispatchTouchEvent',{type:'touchStart',touchPoints:[{x,y}]});
   for (let dy=12;dy<=96;dy+=12) await session.send('Input.dispatchTouchEvent',{type:'touchMove', touchPoints:[{x,y:y-dy}]});
   await session.send('Input.dispatchTouchEvent',{type:'touchEnd',touchPoints:[]});
   await p.waitForFunction(()=>!document.querySelector('#generic-app-view').classList.contains('active'));
 }
 await home();
 await p.locator('.lam-studio-icon').click();
 await p.getByText('Modifié en direct',{exact:true}).waitFor();
 const edited={...next,screenID:'2',editing:true,selectedID:'b'};
 await p.evaluate(x=>window.lamStudioPhone.apply(x),edited);
 const edit=p.locator('.lam-layer-editable');
 const box=await edit.boundingBox();
 await p.mouse.move(box.x+box.width/2,box.y+box.height/2); await p.mouse.down();
 await p.mouse.move(box.x+box.width/2+20,box.y+box.height/2+20,{steps:5}); await p.mouse.up();
 assert(await p.evaluate(()=>window.testEvents.some(x=>x.type==='move' && x.id==='b' && x.x>26 && x.y>130)));
 await home();
 const apps=await p.locator('.app-icon[data-app]').evaluateAll(els=>[...new Set(els.map(x=>x.dataset.app))]);
 for (const id of apps){
   console.log("App", width, id);
   const icon=p.locator(`.app-icon[data-app="${id}"]:visible`).first();
   await icon.click({timeout:3000});
   await p.waitForFunction(()=>document.querySelector('#generic-app-view.active .app-main-content')?.childElementCount>0, undefined, {timeout:3500});
   await home();
 }
 assert.deepEqual(errors,[]);
 assert.deepEqual(external,[]);
 console.log(width,height,'icons',apps.join(','),'errors',errors,'external',external);
 await p.close();
 }
 }finally{await b.close()}
})().catch(err=>{console.error(err);process.exit(1)});
