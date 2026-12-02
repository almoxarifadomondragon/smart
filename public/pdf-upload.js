import {PDF_LIMITS} from './pdf-orders.js';
export const PDF_CONCURRENCY=2;
export async function inspectPdfUpload(file){
 if(!/\.pdf$/i.test(file.name)||file.size<5||file.size>PDF_LIMITS.bytes)throw Error('Selecione um PDF de até 20 MB.');
 if(new TextDecoder().decode(await file.slice(0,5).arrayBuffer())!=='%PDF-')throw Error('A assinatura do arquivo não corresponde a um PDF.');
 const start=performance.now();const buffer=await file.arrayBuffer();const hash=[...new Uint8Array(await crypto.subtle.digest('SHA-256',buffer))].map(x=>x.toString(16).padStart(2,'0')).join('');
 return {hash,hash_ms:performance.now()-start};
}
