// Run before publishing the static artifact. An incompatible rollback must fail.
import fs from 'node:fs';
const read=p=>fs.readFileSync(p,'utf8');
const version='3.3.20261207';
const app=read('public/app.js'),administration=read('public/administration.js'),api=read('public/api.js');
for(const [label,source,token] of [
 ['index',read('public/index.html'),'app.js?v='+version],
 ['app API session',app,'./api.js?v='+version],
 ['administration API session',administration,'./api.js?v='+version],
 ['physical management',app,'./physical-management.js?v='+version],
 ['versioned confirmation',api,"/rest/v1/rpc/finalize_picking_v33"],
 ['effective links',api,"/rest/v1/rpc/get_physical_box_links"],
 ['box cancellation',api,"/rest/v1/rpc/cancel_physical_box"],
 ['uncertain result recovery',read('public/physical-management.js'),'bindPhysicalIntent'],
])if(!source.includes(token))throw Error('Frontend incompatível com V3.3: '+label);
console.log('Frontend V3.3 verificado; módulos de sessão e vínculos vigentes presentes.');
