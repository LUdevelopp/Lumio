/* Lumio: network-first app shell, no IPTV media or credentials cached. */
const CACHE='lumio-app-shell-v1';
const HOME=new URL('index.html',self.registration.scope).href;
self.addEventListener('install',event=>event.waitUntil(self.skipWaiting()));
self.addEventListener('activate',event=>event.waitUntil(self.clients.claim()));
self.addEventListener('fetch',event=>{
 const req=event.request,u=new URL(req.url),scope=new URL(self.registration.scope);
 if(req.method!=='GET'||req.mode!=='navigate'||u.origin!==scope.origin||
    (u.pathname!==scope.pathname&&u.pathname!==new URL(HOME).pathname))return;
 event.respondWith((async()=>{
  try{
   const response=await fetch(req,{cache:'no-store'});
   if(response.ok&&response.headers.get('content-type')?.includes('text/html')){
    try{const c=await caches.open(CACHE);await c.put(HOME,response.clone())}catch{}
   }
   return response;
  }catch(error){
   try{const cached=await caches.match(HOME);if(cached)return cached}catch{}
   return new Response('Lumio est hors ligne. Reconnecte-toi puis recharge la page.',{status:503,headers:{'Content-Type':'text/plain; charset=utf-8'}});
  }
 })());
});
