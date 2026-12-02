import {readFileSync,writeFileSync} from 'node:fs';import {createHash} from 'node:crypto';
globalThis.DOMMatrix=class{};const {readOrderPdf}=await import('../public/pdf-orders.js');const {inspectPdfUpload}=await import('../public/pdf-upload.js');
const reference=JSON.parse(readFileSync('test/fixtures/pdf-bpz-reference.json'));const files=reference.files.map(f=>new File([readFileSync('C:/Users/sn1078588/Downloads/'+f.name)],f.name));
const canonical=[];for(const f of files)canonical.push(await readOrderPdf(f));
const keys=['order','sequence','line','code','description','ordered','project','station','drawing','revision','due','page','warnings','errors'];
for(let n=0;n<reference.files.length;n++)for(let i=0;i<canonical[n].rows.length;i++){const r=canonical[n].rows[i];if(createHash('sha256').update(JSON.stringify(Object.fromEntries(keys.map(k=>[k,r[k]])))).digest('hex')!==reference.files[n].rows[i])throw Error('Regressão '+files[n].name+' linha '+i);}
const results=[];for(const phase of ['before','after']){
 const samples=[];for(let repeat=0;repeat<5;repeat++){
  const started=performance.now();for(let i=0;i<files.length;i++){
   if(phase==='before')await readOrderPdf(files[i]);else await inspectPdfUpload(files[i]);
   const parsed=await readOrderPdf(files[i]);if(JSON.stringify(parsed.rows)!==JSON.stringify(canonical[i].rows))throw Error('Extração diferente');
  }samples.push(performance.now()-started);
 }
 const sorted=[...samples].sort((a,b)=>a-b);results.push({phase,scope:'local extraction model only; excludes HTTP, hosted Storage and Edge latency',files:13,rows:canonical.reduce((n,f)=>n+f.rows.length,0),units:canonical.reduce((n,f)=>n+f.rows.reduce((a,r)=>a+r.ordered,0),0),n:5,median_ms:sorted[2],p95_ms:sorted[4],samples_ms:samples});
}writeFileSync('tmp/v31-pdf-reading.json',JSON.stringify(results,null,2));console.log(JSON.stringify(results,null,2));
