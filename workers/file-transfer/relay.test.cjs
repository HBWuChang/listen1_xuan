// Run after npm ci --prefix ../supabase-proxy. Auth is mocked only inside workerd.
const { Miniflare, Response, convertV4MiniflareOptions } = require('../supabase-proxy/node_modules/miniflare');
const assert = require('node:assert/strict');
const { test } = require('node:test');
const { once } = require('node:events');
const Ws = require('../supabase-proxy/node_modules/ws');

function createRelay(options={}) {
  return new Miniflare(convertV4MiniflareOptions({
    modules: true, scriptPath: __dirname+'/index.js',
    compatibilityDate:'2026-08-01',
    durableObjects:{ROOMS:{className:'AccountRelay',useSQLite:true}},
    outboundService: async request => {
      if(request.headers.get('Authorization')!=='Bearer local') return new Response('',{status:401});
      return Response.json({id:'00000000-0000-4000-b000-000000000001',role:'authenticated',is_anonymous:false});
    },...options
  }));
}
module.exports = {createRelay};
if (require.main === module) test('browser ticket and native v2 share a relay', {timeout:15000}, async t=>{
  const mf=createRelay();
  t.after(()=>mf.dispose());
  const url=(await mf.ready).origin;
  const ws=url.replace(/^http/,'ws');
  const headers={authorization:'Bearer local',apikey:'test','X-Role':'send','X-Room':'a'.repeat(64)};
  const issue=(origin)=>fetch(url+'/v2/ticket',{method:'POST',headers:{...headers,origin,'X-Lanes':'2','X-Role':'receive'}});
  assert.equal((await issue('https://example.org')).status,403);
  const response=await issue(url);
  assert.equal(response.status,200);
  const {ticket}=await response.json();
  const native=new Ws(ws+'/v2',{headers:{...headers,'X-Lane':'0'}});
  const browser=new Ws(ws+'/v2/web',['l1ft',ticket+'.0'],{origin:url});
  t.after(()=>{native.terminate();browser.terminate()});
  const ready=await Promise.all([once(native,'message'),once(browser,'message')]);
  assert.ok(ready.every(([data])=>data.toString()==='ready'));
  assert.equal(browser.protocol,'l1ft');
  native.send(Buffer.alloc(262164,1));
  assert.deepEqual((await once(browser,'message'))[0],Buffer.alloc(262164,1));
  browser.send(Buffer.alloc(20,2));
  assert.deepEqual((await once(native,'message'))[0],Buffer.alloc(20,2));
  for (const lane of [0,2]){
    const duplicate=new Ws(ws+'/v2/web',['l1ft',ticket+'.'+lane],{origin:url});
    const [error]=await once(duplicate,'error');
    assert.match(error.message,/403/);
  }
  browser.close();
  await once(native,'close');
});
