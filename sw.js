/* Keeps a copy of the app on the phone so it opens without a connection. */
var CACHE = "spend-v14";
var ASSETS = ["./", "./index.html", "./apple-touch-icon.png", "./manifest.webmanifest", "./icon-192.png", "./icon-512.png", "./icon-maskable-512.png"];

self.addEventListener("install", function(e){
  e.waitUntil(
    caches.open(CACHE).then(function(c){
      // Skip the browser's HTTP cache so a new version never stores an old page.
      return c.addAll(ASSETS.map(function(u){ return new Request(u, {cache: "reload"}); }));
    }).then(function(){ return self.skipWaiting(); })
  );
});

self.addEventListener("activate", function(e){
  e.waitUntil(
    caches.keys().then(function(keys){
      return Promise.all(keys.map(function(k){
        if(k !== CACHE) return caches.delete(k);
      }));
    }).then(function(){ return self.clients.claim(); })
  );
});

function isPage(req){
  return req.mode === "navigate" || /\/(index\.html)?$/.test(new URL(req.url).pathname);
}

self.addEventListener("fetch", function(e){
  var req = e.request;
  if(req.method !== "GET") return;
  if(new URL(req.url).origin !== self.location.origin) return;  // e.g. Supabase, exchange rates: always live

  if(isPage(req)){
    // The app itself: newest version when online (give up after 4s), saved copy when offline.
    e.respondWith(new Promise(function(resolve){
      var done = false;
      function fallback(){
        if(done) return; done = true;
        caches.match(req).then(function(hit){ resolve(hit || caches.match("./index.html")); });
      }
      var timer = setTimeout(fallback, 4000);
      fetch(req, {cache: "no-store"}).then(function(res){
        if(res && res.status === 200){
          var copy = res.clone(), copy2 = res.clone();
          caches.open(CACHE).then(function(c){ c.put(req, copy); c.put("./index.html", copy2); });
          if(!done){ done = true; clearTimeout(timer); resolve(res); }
        } else fallback();
      }).catch(fallback);
    }));
    return;
  }

  // Icons and the like: saved copy first, refreshed quietly.
  e.respondWith(
    caches.match(req).then(function(hit){
      var net = fetch(req).then(function(res){
        if(res && res.status === 200 && res.type === "basic"){
          var copy = res.clone();
          caches.open(CACHE).then(function(c){ c.put(req, copy); });
        }
        return res;
      }).catch(function(){ return hit; });
      return hit || net;
    })
  );
});
