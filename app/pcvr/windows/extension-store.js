// On the Edge store's own pages: its buttons are dead outside Edge ("not compatible with your browser").
// They keep their place and their words and lead to the player, which fetches the package and asks.
(()=>{
  if(location.origin!=='(store)'||window!==window.top)return;
  const ID=/^installButton-([a-p]{32})$/,PAGE=/^\/addons\/detail\/(?:[^/]+\/)?([a-p]{32})\/?$/;
  let added=[],busy=[],since=0,shown='';
  const sheet=new CSSStyleSheet();
  sheet.replaceSync(`button[data-thru3d]{background:#0f6cbd!important;color:#fff!important;cursor:pointer!important;opacity:1!important}
    button[data-thru3d=busy]::after{content:' …'} button[data-thru3d=added]{background:#107c10!important} button[data-thru3d=added]::after{content:' ✓'}
    [data-thru3d-hidden]{display:none!important}
    button.thru3d-own{position:fixed;right:32px;bottom:32px;z-index:99999;border:0;border-radius:6px;padding:14px 22px;font:600 18px sans-serif}`);
  const paint=()=>{
    if(document.body&&!document.adoptedStyleSheets.includes(sheet))document.adoptedStyleSheets=[...document.adoptedStyleSheets,sheet];
    const page=(PAGE.exec(location.pathname)||[])[1]||'';
    if(page!==shown){shown=page;since=Date.now();for(const b of document.querySelectorAll('.thru3d-own'))b.remove();}
    let real=false;
    for(const b of document.querySelectorAll('button[id^=installButton-]')){
      const id=(ID.exec(b.id)||[])[1];
      if(!id)continue;
      const state=added.includes(id)?'added':busy.includes(id)?'busy':'add';
      if(b.dataset.thru3d!==state)b.dataset.thru3d=state;
      if(b.disabled)b.disabled=false;
      if(id!==page||b.classList.contains('thru3d-own'))continue;
      real=true;
      // The note beside or under the button, which is about browsers other than Edge.
      const by=b.parentElement,over=by&&by.parentElement;
      for(const e of [...by?by.children:[],...over?over.children:[]])
        if(!e.contains(b)&&e.querySelector('svg')&&!e.querySelector('a,button')&&e.dataset.thru3dHidden===undefined)e.dataset.thru3dHidden='';
    }
    // The store may be rebuilt one day. A page about one extension still gets a button, until its own turns up.
    if(real)for(const b of document.querySelectorAll('.thru3d-own'))b.remove();
    else if(page&&Date.now()-since>4000&&!document.getElementById('installButton-'+page)){
      const b=document.createElement('button');
      b.id='installButton-'+page;b.className='thru3d-own';
      b.textContent='+ '+((document.querySelector('h1')||{}).innerText||document.title.split(' - Microsoft')[0]).slice(0,40);
      document.body.append(b);
    }
  };
  addEventListener('click',e=>{
    const b=e.target.closest&&e.target.closest('button[data-thru3d]');
    if(!b)return;
    e.preventDefault();e.stopImmediatePropagation();
    if(b.dataset.thru3d==='add')location.href='/addons/thru3d-add/'+ID.exec(b.id)[1];
  },true);
  addEventListener('thru3d',e=>{added=e.detail.added;busy=e.detail.busy;paint();});
  new MutationObserver(paint).observe(document,{childList:true,subtree:true,attributes:true,attributeFilter:['disabled','id']});
  setInterval(paint,1000);
})();
