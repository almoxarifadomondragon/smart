// Geometry adapter for Mondragon commercial rows, distributions and label blocks.
// Labels enrich distributions; they never create inventory rows.
const clean=v=>String(v??'').trim();
const decimal=v=>/^\d+(?:[.,]\d{1,2})?$/.test(v||'')?Number(v.replace(',','.')):/^\d{1,3}(?:\.\d{3})+,\d{1,2}$/.test(v||'')?Number(v.replaceAll('.','').replace(',','.')):null;
const inDescription=line=>line.cells.filter(c=>c.x>=60&&c.x<355).map(c=>c.text).join(' ');
export function extractDistributions(pages,textRows,validate){
 const result={order:'',date:'',supplier:'',buyer:'',header_project:'',origin:'MONDRAGON-BRASIL',rows:[],warnings:[]};
 const labels=[],commercial=[];let current=null;
 for(const [pageIndex,items] of pages.entries()){
  const lines=textRows(items),all=lines.map(l=>l.text).join('\n');
  const order=all.match(/\bPedido\s+([A-Z]{2}\d{1,20})\b/i)?.[1]?.toUpperCase();
  if(order&&result.order&&order!==result.order)throw Error('O arquivo contém pedidos diferentes. Separe os documentos.');
  result.order ||= order||'';result.date ||= all.match(/Data\s+(\d{2}\/\d{2}\/\d{4})/)?.[1]||'';
  if(pageIndex===0){
   const left=lines.map(l=>l.cells.filter(c=>c.x<290).map(c=>c.text).join(' ')).filter(Boolean);
   const end=left.findIndex(t=>/^(?:Rua\b|R\.|NO\.\s*\d|\d{4,8}(?:-|\s+-)|Tlf|CNPJ|Fornecedor|Comprador)/i.test(t));
   result.supplier_name=left.slice(0,end<0?0:end).filter(t=>!/^Hoja\b/.test(t)).join(' ').trim();
   result.supplier_code=all.match(/Fornecedor\s+(\d{1,20})\b/i)?.[1]||'';result.supplier=result.supplier_name;
   const buyer=lines.find(l=>/^Comprador\b/.test(l.text));
   result.buyer=buyer?lines.filter(l=>l.y<buyer.y&&l.y>buyer.y-65).flatMap(l=>l.cells.filter(c=>c.x>=290&&!/^(?:E-mail|Pedido|Data)/i.test(c.text)).map(c=>c.text)).join(' ').trim():'';
  }
  const projectLabel=items.find(i=>i.str==='Projeto:');
  result.header_project ||= projectLabel?items.find(i=>/^\d+$/.test(i.str)&&i.transform[4]>projectLabel.transform[4]&&i.transform[4]<180&&Math.abs(i.transform[5]-projectLabel.transform[5])<8)?.str||'':'';
  for(const line of lines)for(const cell of line.cells){
   if(!/^Ord:/.test(cell.text))continue;
   const column=l=>l.cells.filter(c=>c.x>=cell.x-1&&c.x<cell.x+185).map(c=>c.text).join(' ');
   const id=column(line).match(/Ord:\s*([A-Z]{2}\d{1,20})\s*-\s*L:\s*(\d+)/i);if(!id)continue;
   const ref=lines.filter(l=>l.y>line.y&&l.y<line.y+32).map(column).find(t=>/^RefFab:/.test(t));
   const below=lines.filter(l=>l.y<line.y&&l.y>line.y-65).map(column).join(' ');
   const dest=below.match(/Dest:\s*(ORDSAT\d{1,20}|\d+\s*-\s*\d+)/i)?.[1];
   const sat=/^ORDSAT/i.test(dest||'');const parts=dest?.split(/\s*-\s*/);
   labels.push({order:id[1].toUpperCase(),line:id[2],code:below.match(/(?:Cod\s+)?Art:\s*((?:BMA|BPZ)\d{7})/i)?.[1]?.toUpperCase()||'',project:sat?dest.toUpperCase():parts?.[0]||'',station:sat?'0':parts?.[1]||'',qty:decimal(below.match(/QTY:\s*([\d,.]+)/i)?.[1]),manufacturer_reference:clean(ref?.replace(/^RefFab:\s*/,'')),page:pageIndex+1});
  }
  if(!/Linha do|Linha\s+do/i.test(all)||!/DESCRI/i.test(all))continue;
  const header=lines.findIndex(l=>/DESCRI/i.test(l.text));
  for(const line of lines.slice(header+1)){
   const description=inDescription(line),material=description.match(/^((?:BMA|BPZ)\d{7})\s*-\s*(.*)/);
   const sequence=line.cells.find(c=>c.x>=32&&c.x<60&&/^\d+$/.test(c.text))?.text;
   if(material||(sequence&&description&&!/^L:/.test(description))){
    current={sequence:sequence||'',code:material?.[1]||'',description:description.replace(/^(?:BMA|BPZ)\d{7}\s*-\s*/,''),total:decimal(line.cells.find(c=>c.x>=355&&c.x<398)?.text),manufacturer_reference:'',manufacturer_name:'',rows:[]};commercial.push(current);continue;
   }
   if(!current)continue;
   const target=line.text.match(/L:\s*(\d+)\s*-\s*(ORDSAT\d{1,20}|\d+)\s*-\s*(\d*)/i);
   if(target){
    const sat=/^ORDSAT/i.test(target[2]),qty=decimal(line.cells.find(c=>c.x>=355&&c.x<398)?.text);
    const drawingFull=description.match(/Plano:\s*(.*?)(?:\s+Rev:|$)/i)?.[1]?.trim()||'';
    const row={order:result.order,sequence:current.sequence,line:target[1],code:current.code,description:current.description,ordered:qty,project:target[2].toUpperCase(),station:sat?'0':target[3],drawing:result.order.startsWith('EZ')?drawingFull:line.text.match(/Plano:\s*(\S+)/i)?.[1]||'',revision:line.text.match(/Rev:\s*(\S+)/i)?.[1]||'',due:line.text.match(/\d{2}\/\d{2}\/\d{4}/)?.[0]||'',page:pageIndex+1,warnings:[]};
    current.rows.push(row);result.rows.push(row);continue;
   }
   if(/^Fab\./.test(description)){current.manufacturer_name=description.match(/^Fab\.\s*(.*?)\s+Ref\./)?.[1]?.trim()||'';current.manufacturer_reference=description.match(/\bRef\.\s*(.*)/)?.[1]?.trim()||'';continue;}
   if(!current.rows.length&&description&&!/^(?:Pedido|Entrega|Unid\.|Prezados|Por favor|Emita|Enviar|A aceitação|Informamos|\*\*\*|Projeto:|Actividad:)/.test(description)&&!line.cells.some(c=>c.x>=355))current.description+=' '+description;
  }
 }
 result.order_prefix=result.order.slice(0,2);result.order_number=result.order.slice(2);result.parser_version=3;result.labels=labels;
 for(const group of commercial){
  if(!group.rows.length){const row={order:result.order,sequence:group.sequence,line:'',code:group.code,description:group.description,ordered:group.total,project:'',station:'',drawing:'',revision:'',due:'',page:1,warnings:['Distribuições não identificadas']};group.rows.push(row);result.rows.push(row);}
  if(group.rows.length===1&&group.rows[0].ordered===null)group.rows[0].ordered=group.total;
  const sum=Math.round(group.rows.reduce((n,r)=>n+Number(r.ordered||0),0)*100)/100;
  for(const row of group.rows){
   const refs=labels.filter(l=>l.order===row.order&&l.line===row.line);const matched=refs.filter(l=>l.code===row.code&&l.project===row.project&&l.station===row.station&&l.qty===row.ordered);
   row.errors=validate(row);
   if(sum!==group.total)row.errors.push('Soma das distribuições difere da quantidade comercial');
   if(refs.length&&matched.length!==refs.length)row.warnings.push('Divergência entre tabela e etiqueta');
   const values=[...new Set(matched.map(l=>l.manufacturer_reference).filter(Boolean))];
   const ref=values.length===1?values[0]:group.manufacturer_reference;
   if(values.length>1||values.length===1&&group.manufacturer_reference&&values[0]!==group.manufacturer_reference)(row.reconciliation_warnings||=[]).push('Divergência de referência de fabricação entre tabela e etiqueta');
   Object.assign(row,{parser_version:3,supplier_code:result.supplier_code,supplier_name:result.supplier_name,manufacturer_reference:ref,table_manufacturer_reference:group.manufacturer_reference,manufacturer_name:group.manufacturer_name,drawing_code:/^BP\d+-\d+-\d+(?:\S*)?$/.test(ref)?ref:'',order_sequence:row.sequence,commercial_quantity:group.total,commercial_distribution_total:sum,destination_type:/^ORDSAT/.test(row.project)?'SAT':'PROJECT',label_evidence:refs});
   if(!row.supplier_name)row.warnings.push('Fornecedor não identificado; confira o cabeçalho');
  }
 }
 const seen=new Set();for(const r of result.rows){const id=[r.order,r.line].join('|');if(seen.has(id))r.errors.push('Linha lógica repetida na tabela');seen.add(id);}
 if(!result.rows.length)throw Error('Nenhuma tabela de pedido reconhecida. PDF digitalizado requer uma versão com camada de texto.');if(result.rows.length>5000)throw Error('Quantidade de linhas excede o limite.');return result;
}
