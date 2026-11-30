import {extractDistributions} from './pdf-order-v3.js';
// PDF.js 5.6.205 is served locally. Only text and geometry are read.
export const PDF_LIMITS = Object.freeze({files:25, bytes:20*1024*1024, pages:200, rows:5000});

export function textRows(items) {
 const rows=[];
 for(const item of items.filter(i=>i.str?.trim()).sort((a,b)=>b.transform[5]-a.transform[5]||a.transform[4]-b.transform[4])) {
  const y=item.transform[5];
  let row=rows.find(r=>Math.abs(r.y-y)<3);
  if(!row){row={y,cells:[]};rows.push(row);}
  row.cells.push({text:item.str,x:item.transform[4]});
 }
 return rows.sort((a,b)=>b.y-a.y).map(row=>({...row,cells:row.cells.sort((a,b)=>a.x-b.x),text:row.cells.sort((a,b)=>a.x-b.x).map(c=>c.text).join(' ').replace(/\s+/g,' ').trim()}));
}
const decimal = text => {
 if(/^\d+(?:[.,]\d{1,2})?$/.test(text||''))return Number(text.replace(',','.'));
 if(/^\d{1,3}(?:\.\d{3})+,\d{1,2}$/.test(text||''))return Number(text.replaceAll('.','').replace(',','.'));
 return null;
};
const clean = value => String(value||'').trim();
export function validateOrderRow(row) {
 const errors=[];
 if(!/^[A-Z]{2}\d{1,20}$/.test(row.order||''))errors.push('Pedido não identificado');
 if(!/^\d{1,20}$/.test(row.line||''))errors.push('Referência L: não identificada');
 if(!/^\d{1,20}$/.test(row.sequence||''))errors.push('Sequencial não identificado');
 if(!/^(?:BMA|BPZ)\d{7}$/.test(row.code||''))errors.push('Código BMA/BPZ inválido');
 if(!(/^[0-9]{1,20}$/.test(row.project||'')&&/^[0-9]{1,20}$/.test(row.station||'')||/^ORDSAT[0-9]{1,20}$/.test(row.project||'')&&row.station==='0'))errors.push('Projeto ou estação inválidos');
 if(!Number.isFinite(row.ordered)||row.ordered<=0||row.ordered>999999||Math.abs(Math.round(row.ordered*100)-row.ordered*100)>0.00001)errors.push('Quantidade solicitada inválida');
 if(row.commercial_distribution_total!==undefined&&row.commercial_distribution_total!==row.commercial_quantity)errors.push('Soma das distribuições difere da quantidade comercial');
 if(!clean(row.description))errors.push('Descrição não identificada');
 return errors;
}
export function parseOrderPages(pages){return extractDistributions(pages,textRows,validateOrderRow);}

export async function readOrderPdf(file,onProgress=()=>{}) {
 if(!/\.pdf$/i.test(file.name)||file.size>PDF_LIMITS.bytes||file.size<5)throw Error('Selecione um PDF de até 20 MB.');
 const data=new Uint8Array(await file.arrayBuffer());
 if(new TextDecoder().decode(data.slice(0,5))!=='%PDF-')throw Error('A assinatura do arquivo não corresponde a um PDF.');
 const pdfjs=await import('./vendor/pdfjs/pdf.mjs');
 pdfjs.GlobalWorkerOptions.workerSrc=new URL('./vendor/pdfjs/pdf.worker.mjs',import.meta.url).href;
 let pdf,task;
 try{
  task=pdfjs.getDocument({data:data.slice(),isEvalSupported:false,enableXfa:false,stopAtErrors:true});
  pdf=await task.promise;
  if(pdf.numPages>PDF_LIMITS.pages)throw Error('O PDF excede 200 páginas.');
  const pages=[];
  for(let n=1;n<=pdf.numPages;n++){const page=await pdf.getPage(n);pages.push((await page.getTextContent()).items);onProgress(n,pdf.numPages);page.cleanup();}
  const parsed=parseOrderPages(pages);
  return {...parsed,pages:pdf.numPages,hash:Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',data)),b=>b.toString(16).padStart(2,'0')).join('')};
 }catch(error){
  if(error.name==='PasswordException')throw Error('PDF protegido por senha. Forneça uma cópia desbloqueada.');
  if(error.name==='InvalidPDFException'||error.name==='FormatError')throw Error('PDF corrompido ou inválido. Solicite uma nova cópia do pedido.');
  throw error;
 }
 finally{await task?.destroy();}
}

export function groupOrderRows(rows) {
 const groups=new Map();
 for(const row of rows){const key=row.project+'|'+row.station;const group=groups.get(key)||{project:row.project,station:row.station,rows:[],qty:0};group.rows.push(row);group.qty=Math.round((group.qty+Number(row.quantity??row.ordered))*100)/100;groups.set(key,group);}
 return [...groups.values()].sort((a,b)=>a.project.localeCompare(b.project)||a.station.localeCompare(b.station));
}
