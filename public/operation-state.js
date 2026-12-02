export async function durableWrite({send,lookup,onState=()=>{}}){
 onState('Salvando');
 try{const result=await send();onState('Concluído');return result;}
 catch(error){
  if(error.code==='P4093'){onState('Conflito');throw error;}
  if(error.beforeWrite||!error.uncertain&&error.status&&error.status<500){onState('Falhou');throw error;}
  onState('Confirmando resultado');
  try{const result=await lookup();if(result?.state==='completed'){onState('Concluído');return result;}}catch{}
  const uncertain=new Error('Resultado incerto. Consulte o estado atual antes de tentar novamente.');uncertain.uncertain=true;onState('Resultado incerto');throw uncertain;
 }
}
export async function boundedQueue(values,worker,concurrency=2){
 let cursor=0;const results=new Array(values.length);
 await Promise.all(Array.from({length:Math.min(Math.max(1,concurrency),values.length)},async()=>{
  for(;;){const index=cursor++;if(index>=values.length)return;try{results[index]={status:'fulfilled',value:await worker(values[index],index)};}catch(reason){results[index]={status:'rejected',reason};}}
 }));return results;
}
