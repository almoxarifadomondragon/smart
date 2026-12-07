const URL = 'https://qrcpprvxjgcnlxyushsg.supabase.co';
const KEY = 'sb_publishable_r2eHPLJGxh7BDzq-kb1xSQ_uoWHRevl';
let session,refreshing;
const REQUEST_TIMEOUTS={read:20000,write:45000,pdf:120000,auth:15000};
async function limitedFetch(url,options,timeout){
 const controller=new AbortController();let timer;
 try{return await Promise.race([(async()=>{const response=await fetch(url,{...options,signal:controller.signal});const data=await response.json().catch(()=>null);return {response,data};})(),new Promise((_,reject)=>{timer=setTimeout(()=>{controller.abort();const error=new Error('O limite de espera foi atingido. Consulte o resultado antes de repetir uma gravação.');error.code='CLIENT_TIMEOUT';error.uncertain=options.method!=='GET';reject(error);},timeout);})]);}
 catch(error){if(!error.status)error.uncertain=options.method!=='GET';throw error;}finally{clearTimeout(timer);}
}

export const setSession = value => {session=value;};
async function request(path,method='GET',body,form=false) {
  if(session?.expires_at && session.expires_at*1000 < Date.now()+60000 && !path.startsWith('/auth/v1/token')) {
    refreshing ||= (async()=>{const {response,data}=await limitedFetch(URL+'/auth/v1/token?grant_type=refresh_token',{method:'POST',headers:{apikey:KEY,'Content-Type':'application/json'},body:JSON.stringify({refresh_token:session.refresh_token})},REQUEST_TIMEOUTS.auth);if(!response.ok)throw new Error('Sua sessão expirou. Saia e entre novamente.');session=data;})().finally(()=>{refreshing=null;});
    try{await refreshing;}catch(error){error.beforeWrite=true;error.uncertain=false;throw error;}
  }
  const {response,data}=await limitedFetch(URL+path,{method,headers:{apikey:KEY,...(session?{Authorization:`Bearer ${session.access_token}`} : {}),...(!form?{'Content-Type':'application/json'}:{})},...(body?{body:form?body:JSON.stringify(body)}:{})},path.includes('/import-pdf-order')?REQUEST_TIMEOUTS.pdf:method==='GET'?REQUEST_TIMEOUTS.read:REQUEST_TIMEOUTS.write);
  if (!response.ok) {const error=new Error(data?.msg || data?.message || data?.error_description || 'Não foi possível conectar ao Supabase.');error.code=data?.code;error.status=response.status;error.uncertain=response.status>=500;throw error;}
  return data;
}
export const login = (email,password) => request('/auth/v1/token?grant_type=password','POST',{email,password});
export const logout = () => request('/auth/v1/logout','POST');
export const getDashboard = () => request('/rest/v1/rpc/get_picking_dashboard','POST',{});
export const searchPhysicalBoxes = parameters => request('/rest/v1/rpc/search_physical_boxes','POST',parameters);
export const searchDocuments = parameters => request('/rest/v1/rpc/search_picking_documents_v3','POST',parameters);
export async function getDocument(id){const rows=await request('/rest/v1/picking_documents?select=*&id=eq.'+encodeURIComponent(id));if(!rows?.length)throw new Error('Separação não encontrada ou sem permissão de consulta.');return rows[0];}
export const createDocument = (project,station) => request('/rest/v1/rpc/create_picking','POST',{p_project:project,p_station:station});
export const saveDocument = doc => request('/rest/v1/rpc/save_picking_versioned','POST',{p_id:doc.id,p_project:doc.project,p_station:doc.station,p_boxes:doc.boxes,p_items:doc.items,p_revision:doc.revision??0});
export const listPhysicalBoxes = (project,station,search='') => request('/rest/v1/rpc/list_physical_boxes','POST',{p_project:project,p_station:station,p_search:search});
export const createPhysicalBox = (documentId,id,name) => request('/rest/v1/rpc/create_physical_box','POST',{p_document:documentId,p_id:id,p_name:name});
export const getPhysicalBox = id => request('/rest/v1/rpc/get_physical_box','POST',{p_id:id});
export const previewBoxDelivery = (id,reason,options) => request('/rest/v1/rpc/preview_box_delivery','POST',{p_id:id,p_reason:reason,...(options?{p_options:options}:{})});
export const getBoxDelivery = id => request('/rest/v1/rpc/get_box_delivery','POST',{p_id:id});
export const closePhysicalBox = (id,review,reason,observations,options) => request('/rest/v1/rpc/close_physical_box','POST',{p_id:id,p_expected:review.fingerprint,p_reason:reason,p_observations:observations,...(options?{p_options:options}:{})});
export const sendBoxDelivery = (id,resend) => request('/functions/v1/send-box-delivery','POST',{id,...resend});
export const reconcileBoxDelivery = (id,sent,note) => request('/rest/v1/rpc/reconcile_box_delivery_email','POST',{p_id:id,p_sent:sent,p_note:note});
export const finalizeDocument = async (id,approval) => {
 return request('/rest/v1/rpc/finalize_picking_v33','POST',{p_id:id,p_revision:approval.documentRevision,p_unbound_ack:approval.unboundAcknowledged===true,p_additional:approval.additional,p_exception_reason:approval.reason,p_expected:approval.fingerprint,p_material_eletrico:approval.material_eletrico===true});
};
export const cancelPhysicalBox = parameters => request('/rest/v1/rpc/cancel_physical_box','POST',parameters);
export const getPhysicalOperation = id => request('/rest/v1/rpc/get_physical_box_operation','POST',{p_operation_id:id});
export const getPhysicalLinks = id => request('/rest/v1/rpc/get_physical_box_links','POST',{p_document_id:id});
export const getPhysicalAdjustments = id => request('/rest/v1/rpc/get_physical_box_adjustment_history','POST',{p_document_id:id});
export const previewPhysicalAdjustment = parameters => request('/rest/v1/rpc/preview_physical_box_adjustment','POST',parameters);
export const adjustPhysicalLink = parameters => request('/rest/v1/rpc/adjust_confirmed_physical_box_link','POST',parameters);
export const findSimilarPhysicalBoxes = (project,station,name) => request('/rest/v1/rpc/find_similar_physical_boxes','POST',{p_project:project,p_station:station,p_name:name});
export const createAndBindPhysicalBox = parameters => request('/rest/v1/rpc/create_and_bind_physical_box','POST',parameters);
export const sendManifest = id => request('/functions/v1/send-manifest','POST',{id});
export const verifyGmail = () => request('/functions/v1/send-manifest','POST',{action:'verify'});
export const getRecipients = () => request('/rest/v1/notification_recipients?select=role,email&order=role,email');
export const saveRecipients = recipients => request('/rest/v1/rpc/set_recipients','POST',{p_recipients:recipients,p_include_electrical:true});

export async function getMembership(userId) {
 const rows=await request('/rest/v1/app_members?select=user_id,full_name,role&active=eq.true&user_id=eq.'+encodeURIComponent(userId));
 if(!rows?.length)throw new Error('Usuário não autorizado no almoxarifado. Solicite acesso ao administrador.');
 return rows[0];
}
// Keyset iteration continues even when the server caps a page below our requested limit.
// The complete list remains shared with recipient review; UI filtering never changes it.
export async function getManagers(){
 const rows=[];let cursor=null;
 for(;;){
  const page=await request('/rest/v1/project_managers?select=*&order=id.asc&limit=200'+(cursor?'&id=gt.'+encodeURIComponent(cursor):''));
  if(!Array.isArray(page))throw new Error('Resposta inválida ao carregar gestores.');
  if(!page.length)break;
  const next=page.at(-1).id;
  if(!next||(cursor&&next<=cursor))throw new Error('Não foi possível recuperar todos os gestores. Tente novamente.');
  rows.push(...page);cursor=next;
 }
 return rows.sort((a,b)=>String(a.project_code).localeCompare(String(b.project_code))||String(a.id).localeCompare(String(b.id)));
}
export const saveManager=m=>request('/rest/v1/rpc/save_project_manager_named','POST',{p_id:m.id||null,p_project:m.project_code,p_email:m.email,p_active:m.active,p_name:m.responsible_name||''});
export const previewRecipients=(id,additional,reason,material_eletrico=false)=>request('/rest/v1/rpc/preview_recipients','POST',{p_id:id,p_additional:additional,p_exception_reason:reason||null,p_material_eletrico:material_eletrico});
export const manageUsers=body=>request('/functions/v1/manage-users','POST',body);
export const resolveEmail=(id,sent,note)=>request('/rest/v1/rpc/resolve_manifest_email','POST',{p_id:id,p_sent:sent,p_note:note});
export const authUser=()=>request('/auth/v1/user');
export const setPassword=password=>request('/auth/v1/user','PUT',{password});
export const verifyPasswordLink=(token_hash,type)=>request('/auth/v1/verify','POST',{token_hash,type});
export const beginPdfImport=id=>request('/rest/v1/rpc/begin_pdf_import','POST',{p_id:id});
export const stagePdfOrder=(batch,file)=>{const form=new FormData();form.set('batch',batch);form.set('file',file);return request('/functions/v1/import-pdf-order','POST',form,true);};
export const previewPdfImport=id=>request('/rest/v1/rpc/preview_pdf_import','POST',{p_id:id});
export const confirmPdfImport=(id,selection)=>request('/rest/v1/rpc/confirm_pdf_import','POST',{p_id:id,p_selection:selection});
export const startPdfPicking=id=>request('/rest/v1/rpc/start_pdf_picking','POST',{p_id:id});
export const pdfImportHistory=(filters,page)=>request('/rest/v1/rpc/pdf_import_history','POST',{p_filters:filters,p_page:page});
export const pdfOrderFile=id=>request('/functions/v1/import-pdf-order','POST',{file_id:id});
export const cancelPdfImport=(id,reason)=>request('/rest/v1/rpc/cancel_pdf_import','POST',{p_id:id,p_reason:reason});
export const reviewPdfOrderLine=(file,index,reason)=>request('/rest/v1/rpc/review_pdf_order_line','POST',{p_file:file,p_index:index,p_reason:reason});
export const pdfImportDetails=id=>request('/rest/v1/rpc/pdf_import_details','POST',{p_id:id});

export const previewItemDuplicates=(document,item)=>request('/rest/v1/rpc/preview_item_duplicates','POST',{p_document:document,p_item:item});

export const supplierSuggestions=()=>request('/rest/v1/rpc/supplier_suggestions','POST',{});

export const lookupItemMetadata=(code,order,line,project,station)=>request('/rest/v1/rpc/lookup_item_metadata','POST',{p_code:code,p_order:order,p_line:line,p_project:project,p_station:station});

export const updatePickingSupplierBatch=parameters=>request('/rest/v1/rpc/update_picking_supplier_batch','POST',parameters);
export const supplierOperation=(id,operation)=>request('/rest/v1/rpc/get_picking_supplier_operation','POST',{p_id:id,p_operation:operation});

export const cancelPicking=parameters=>request('/rest/v1/rpc/cancel_picking','POST',parameters);
export const getPickingCancellation=(id,operation)=>request('/rest/v1/rpc/get_picking_cancellation','POST',{p_id:id,p_operation_id:operation});
