// One renderer for the downloaded manifest and its Gmail attachment.
import {PDFDocument,StandardFonts,rgb,PageSizes} from './vendor/pdf-lib/pdf-lib.esm.min.js';
import {supplierLabel,supplierSummary} from './item-metadata.js';
const time=v=>v?new Date(v).toLocaleString('pt-BR',{timeZone:'America/Sao_Paulo'}):'Rascunho';
export async function createManifestPdf(doc){
 const pdf=await PDFDocument.create(),regular=await pdf.embedFont(StandardFonts.Helvetica),bold=await pdf.embedFont(StandardFonts.HelveticaBold);
 pdf.setTitle('MONDRAGON - Romaneio '+String(doc.number).padStart(6,'0'));pdf.setSubject('Fornecedores e rastreabilidade do romaneio');
 const text=v=>[...String(v??'')].map(c=>{try{regular.encodeText(c);return c;}catch{return '?';}}).join('');
 const wrap=(value,width,size=9)=>{const lines=[];for(const para of text(value).split(/\r?\n/)){let line='';for(const word of para.split(/\s+/)){if(regular.widthOfTextAtSize(line+' '+word,size)>width&&line){lines.push(line);line='';}if(regular.widthOfTextAtSize(word,size)>width){for(const char of word){if(regular.widthOfTextAtSize(line+char,size)>width){lines.push(line);line='';}line+=char;}}else line+=(line?' ':'')+word;}lines.push(line);}return lines;};
 let page,y;const margin=32,[w,h]=PageSizes.A4;
 const draw=(value,size=9,strong=false,color=rgb(.16,.18,.21))=>{page.drawText(text(value),{x:margin,y,size,font:strong?bold:regular,color});y-=size+5;};
 const next=()=>{page=pdf.addPage([w,h]);y=h-margin;draw('MONDRAGON ASSEMBLY - ALMOXARIFADO SMART',12,true,rgb(.8,.12,.18));draw('Romaneio #'+String(doc.number).padStart(6,'0'),18,true);draw('Projeto: '+doc.project+' | Estação: '+doc.station+(/^ORDSAT/.test(doc.project)?' | Destino SAT':''));for(const line of wrap('Responsável: '+doc.responsible+' | Confirmação: '+time(doc.confirmed_at),w-2*margin))draw(line);for(const line of wrap(supplierSummary(doc.items),w-2*margin))draw(line);y-=8;};
 next();
 for(const box of doc.boxes){if(y<130)next();draw('CAIXA: '+box.name+(box.physical_box_code?' | '+box.physical_box_code:''),11,true);
  for(const item of doc.items.filter(i=>i.box===box.id)){
   const lines=[item.code+' | Qtd.: '+Number(item.qty).toLocaleString('pt-BR',{maximumFractionDigits:2}),item.description||'', 'Fornecedor: '+supplierLabel(item)+(item.supplier_code?' | Cod.: '+item.supplier_code:''),'Ref. fabricação / BP: '+(item.manufacturer_reference||item.drawing_code||'Nao informado'),'Pedido: '+(item.source_order||item.purchase_order_full||item.purchase_order||'Nao informado')+' | Linha: '+(item.source_line||item.purchase_order_item||'-')+' | Comercial: '+(item.order_sequence||'-')+' | NF: '+(item.invoice_number||'Nao informada'),'Leitura: '+time(item.scanned_at)+' | Almoxarife: '+item.operator].filter(Boolean).flatMap(v=>wrap(v,w-2*margin));
   if(y-lines.length*14<45)next();for(const [i,line] of lines.entries())draw(line,9,i===0);y-=10;
  }y-=8;
 }
 const count=pdf.getPageCount();for(const [i,p] of pdf.getPages().entries())p.drawText('MONDRAGON | '+(i+1)+' / '+count+(doc.status==='confirmed'?' | Confirmado':doc.status==='cancelled'?' | CANCELADA - SOMENTE CONSULTA':' | RASCUNHO'),{x:margin,y:20,size:8,font:regular,color:rgb(.4,.4,.4)});
 return pdf.save();
}
