(()=>{'use strict';
const sb=window.__genzbagAdminClient||(window.__genzbagAdminClient=window.supabase?.createClient('https://pihesnxftmrzmsoikvfz.supabase.co','sb_publishable_r14npkqDg7b8nthhvljX3A_HugjXL1S',{auth:{persistSession:true,autoRefreshToken:true,detectSessionInUrl:true,flowType:'pkce',storageKey:'genzbag-admin-auth-v1'}})||null);
const $=id=>document.getElementById(id),esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const money=(v,c)=>new Intl.NumberFormat('en-UG',{maximumFractionDigits:0}).format(Number(v||0))+' '+(c||'UGX');
let marketplaceAdminCategories=[];
function renderMarketplaceProductCategories(){
 const select=$('marketAdminProductCategory');if(!select)return;
 const previous=select.value;
 select.innerHTML=(marketplaceAdminCategories.length?'<option value="">Select a Marketplace category</option>':'<option value="">No active Marketplace categories available</option>')+marketplaceAdminCategories.map(c=>'<option value="'+esc(c.id)+'">'+esc(c.name)+' ('+esc(c.listing_type)+')</option>').join('');
 if(marketplaceAdminCategories.some(c=>c.id===previous))select.value=previous;
 syncMarketplaceProductDelivery();
}
function syncMarketplaceProductDelivery(){
 const category=marketplaceAdminCategories.find(c=>c.id===$('marketAdminProductCategory')?.value);
 const type=$('marketAdminProductType'),delivery=$('marketAdminProductDelivery');
 const options=category?(category.listing_type==='physical'?[['shipping','Shipping'],['collection','Collection']]:(['digital','learning'].includes(category.listing_type)?[['download','Digital download']]:[['service_delivery','Service delivery'],['appointment','Appointment']])):[];
 if(type)type.value=category?category.listing_type.charAt(0).toUpperCase()+category.listing_type.slice(1):'Select a category first';
 if(delivery){const previous=delivery.value;delivery.innerHTML=options.map(o=>'<option value="'+o[0]+'">'+o[1]+'</option>').join('');delivery.disabled=!category;if(options.some(o=>o[0]===previous))delivery.value=previous;}
}
function table(headers,rows){return rows.length?'<div class="table-wrap"><table><thead><tr>'+headers.map(x=>'<th>'+x+'</th>').join('')+'</tr></thead><tbody>'+rows.join('')+'</tbody></table></div>':'<div class="empty">No records found.</div>';}
async function requireAdmin(){const {data,error}=await sb.auth.getUser();if(error||data.user?.app_metadata?.role!=='admin')throw Error('Administrator authorization is required.');return data.user;}
async function loadMarketplaceAdmin(){
 const user=await requireAdmin();
 const catsQ=await sb.from('marketplace_categories').select('id,name,slug,commission_rate,is_active,listing_type').order('sort_order');
 if(catsQ.error)throw Error('Product categories could not be loaded: '+catsQ.error.message);
 const cats=catsQ.data||[];
 marketplaceAdminCategories=cats.filter(x=>x.is_active);
 renderMarketplaceProductCategories();
 const [sellersQ,listingsQ,ordersQ,payoutsQ,disputesQ,refundsQ]=await Promise.all([
  sb.from('marketplace_sellers').select('user_id,store_name,store_description,country_code,status,created_at,review_note').order('created_at',{ascending:false}).limit(100),
  sb.from('marketplace_listings').select('id,seller_id,title,listing_type,price_amount,currency,status,created_at,rejection_note').order('created_at',{ascending:false}).limit(150),
  sb.from('marketplace_orders').select('id',{count:'exact',head:true}),
  sb.from('marketplace_withdrawals').select('id,seller_id,amount,currency,payout_method,payout_details,status,provider_reference,created_at').order('created_at',{ascending:false}).limit(100),
  sb.from('marketplace_disputes').select('id,order_id,order_item_id,opened_by,seller_id,reason,description,status,seller_response,resolution_note,created_at').order('created_at',{ascending:false}).limit(100),
  sb.from('marketplace_refunds').select('id,order_item_id,amount,currency,refund_method,external_reference,status,created_at').order('created_at',{ascending:false}).limit(100)
 ]);
 for(const q of [sellersQ,listingsQ,ordersQ,payoutsQ,disputesQ,refundsQ])if(q.error)throw q.error;
 const sellers=sellersQ.data||[],listings=listingsQ.data||[],payouts=payoutsQ.data||[],disputes=disputesQ.data||[],refunds=refundsQ.data||[];
 const {data:financeData,error:financeError}=await sb.functions.invoke('admin-management',{body:{action:'get_marketplace_financial_summary'}});
 const finance=financeData?.summary||null;
 const financeHost=$('marketAdminFinance');
 if(financeHost){
  if(financeError||financeData?.error||!finance){
   financeHost.innerHTML='<div class="empty">Financial reconciliation could not be loaded. '+esc(financeData?.error||financeError?.message||'Try refreshing.')+'</div>';
  }else{
   const totals=finance.currency_totals||[];
   const rows=totals.map(x=>'<tr><td><strong>'+esc(x.currency)+'</strong></td><td>'+money(x.gross_collections,x.currency)+'</td><td>'+money(x.recorded_refunds,x.currency)+'</td><td>'+money(x.net_after_recorded_refunds,x.currency)+'</td><td>'+money(x.commission_gross,x.currency)+'</td><td>'+money(x.commission_refunded,x.currency)+'</td><td>'+money(x.seller_ledger_net,x.currency)+'</td><td>'+money(x.paid_manual_payouts,x.currency)+'</td><td>'+money(x.pending_payout_reservations,x.currency)+'</td></tr>');
   const counts=finance.counts||{};
   financeHost.innerHTML='<div class="grid metrics-grid"><article class="metric"><small>Total orders</small><strong>'+Number(counts.orders_total||0)+'</strong></article><article class="metric"><small>Paid / refunded orders</small><strong>'+Number(counts.orders_paid||0)+'</strong></article><article class="metric"><small>Pending payments</small><strong>'+Number(counts.orders_pending_payment||0)+'</strong></article><article class="metric"><small>Open disputes</small><strong>'+Number(counts.open_disputes||0)+'</strong></article><article class="metric"><small>Refund records</small><strong>'+Number(counts.refund_records||0)+'</strong></article><article class="metric"><small>Open payout requests</small><strong>'+Number(counts.payout_requests_open||0)+'</strong></article></div>'+
   table(['Currency','Gross collections','Recorded refunds','Net after refunds','Gross commission','Commission reversed','Seller ledger net','Paid manual payouts','Reserved payouts'],rows)+
   '<div class="notice" style="margin-top:14px"><strong>Reconciliation notes:</strong> '+esc(finance.refund_basis||'Refunds are manually recorded.')+' Cash position: '+esc(finance.cash_position||'Not available.')+' Figures are ledger/provider records, not proof of cash reserves. Reconcile against provider statements and bank/mobile-money records.</div><small class="muted">Generated '+new Date(finance.generated_at).toLocaleString()+'</small>';
  }
 }

 const refundByItem=Object.fromEntries(refunds.map(x=>[x.order_item_id,x]));
 $('marketAdminSellerCount').textContent=sellers.filter(x=>x.status==='pending_review').length;
 $('marketAdminPendingCount').textContent=listings.filter(x=>x.status==='pending_review').length;
 $('marketAdminApprovedCount').textContent=listings.filter(x=>x.status==='approved').length;
 $('marketAdminOrderCount').textContent=ordersQ.count||0;
 $('marketAdminSellers').innerHTML=table(['Shop','Country','Status','Submitted','Actions'],sellers.map(x=>'<tr><td><strong>'+esc(x.store_name)+'</strong><small>'+esc(x.user_id)+'</small></td><td>'+esc(x.country_code)+'</td><td>'+esc(x.status.replace(/_/g,' '))+'</td><td>'+new Date(x.created_at).toLocaleDateString()+'</td><td>'+(x.status==='pending_review'?'<div class="actions"><button class="btn" data-market-seller="'+esc(x.user_id)+'" data-decision="approved">Approve</button><button class="btn danger" data-market-seller="'+esc(x.user_id)+'" data-decision="rejected">Reject</button></div>':(x.status==='approved'?'<button class="btn danger" data-market-seller="'+esc(x.user_id)+'" data-decision="suspended">Suspend</button>':'<button class="btn secondary" data-market-seller="'+esc(x.user_id)+'" data-decision="approved">Approve</button>'))+'</td></tr>'));
 const sellerNames=Object.fromEntries(sellers.map(x=>[x.user_id,x.store_name]));
 $('marketAdminListings').innerHTML=table(['Listing','Seller','Type','Price','Status','Actions'],listings.map(x=>'<tr><td><strong>'+esc(x.title)+'</strong><small>'+esc(x.id)+'</small></td><td>'+esc(sellerNames[x.seller_id]||x.seller_id)+'</td><td>'+esc(x.listing_type)+'</td><td>'+money(x.price_amount,x.currency)+'</td><td>'+esc(x.status.replace(/_/g,' '))+'</td><td>'+(x.status==='pending_review'?'<div class="actions"><button class="btn" data-market-listing="'+esc(x.id)+'" data-decision="approved">Approve</button><button class="btn danger" data-market-listing="'+esc(x.id)+'" data-decision="rejected">Reject</button></div>':(x.status==='approved'?'<button class="btn danger" data-market-listing="'+esc(x.id)+'" data-decision="suspended">Suspend</button>':'<button class="btn secondary" data-market-listing="'+esc(x.id)+'" data-decision="approved">Approve</button>'))+'</td></tr>'));
 $('marketAdminCategories').innerHTML=table(['Category','Listing type','Commission %','Status','Action'],cats.map(x=>'<tr><td><strong>'+esc(x.name)+'</strong></td><td>'+esc(x.listing_type)+'</td><td><input aria-label="Commission for '+esc(x.name)+'" type="number" min="0" max="30" step="0.5" value="'+Number(x.commission_rate)+'" id="market-rate-'+esc(x.id)+'" style="width:82px;padding:7px;border:1px solid #dce5de;border-radius:8px"></td><td>'+ (x.is_active?'Active':'Inactive')+'</td><td><button class="btn secondary" data-market-category="'+esc(x.id)+'">Save rate</button></td></tr>'));
 $('marketAdminPayouts').innerHTML=table(['Seller','Amount','Destination','Status','Requested','Admin actions'],payouts.map(x=>{
  const details=x.payout_details||{};
  const destination=x.payout_method==='mobile_money'?(details.phone_number||'Mobile money'):[details.bank_name,details.account_name,details.account_number].filter(Boolean).join(' · ')||'Bank transfer';
  let actions='';
  if(x.status==='pending')actions='<button class="btn secondary" data-market-payout="'+esc(x.id)+'" data-decision="under_review">Review</button> <button class="btn" data-market-payout="'+esc(x.id)+'" data-decision="approved">Approve</button> <button class="btn danger" data-market-payout="'+esc(x.id)+'" data-decision="rejected">Reject</button>';
  else if(x.status==='under_review')actions='<button class="btn" data-market-payout="'+esc(x.id)+'" data-decision="approved">Approve</button> <button class="btn danger" data-market-payout="'+esc(x.id)+'" data-decision="rejected">Reject</button>';
  else if(x.status==='approved')actions='<button class="btn" data-market-payout="'+esc(x.id)+'" data-decision="processing">Mark processing</button>';
  else if(x.status==='processing')actions='<button class="btn" data-market-payout="'+esc(x.id)+'" data-decision="paid">Record paid</button>';
  return '<tr><td>'+esc(sellerNames[x.seller_id]||x.seller_id)+'</td><td>'+money(x.amount,x.currency)+'</td><td>'+esc(destination)+'</td><td>'+esc(x.status.replace(/_/g,' '))+'</td><td>'+new Date(x.created_at).toLocaleDateString()+'</td><td><div class="actions">'+(actions||'—')+'</div></td></tr>';
 }));
 $('marketAdminDisputes').innerHTML=table(['Order item','Opened by','Seller','Reason','Details','Seller response','Status','Refund / actions'],disputes.map(x=>{
  const refund=refundByItem[x.order_item_id];
  let actions='';
  if(x.status==='open'||x.status==='under_review')actions='<div class="actions"><button class="btn" data-market-dispute="'+esc(x.id)+'" data-resolution="seller_complete">Seller to fulfil</button><button class="btn secondary" data-market-dispute="'+esc(x.id)+'" data-resolution="customer_refund">Customer refund required</button><button class="btn danger" data-market-dispute="'+esc(x.id)+'" data-resolution="close_no_action">Close</button></div>';
  else if(x.status==='resolved_customer'&&!refund)actions='<button class="btn" data-market-refund="'+esc(x.order_item_id)+'">Record manual refund</button>';
  else if(refund)actions='<span>Manual record: '+money(refund.amount,refund.currency)+' · '+esc(refund.external_reference)+'</span>';
  return '<tr><td>'+esc(x.order_item_id.slice(0,8).toUpperCase())+'</td><td>'+esc(x.opened_by.slice(0,8))+'</td><td>'+esc(sellerNames[x.seller_id]||x.seller_id)+'</td><td>'+esc(x.reason.replace(/_/g,' '))+'</td><td>'+esc(x.description)+'</td><td>'+esc(x.seller_response||'—')+'</td><td>'+esc(x.status.replace(/_/g,' '))+'</td><td>'+actions+'</td></tr>';
 }));

}
document.addEventListener('click',async e=>{
 const sellerBtn=e.target.closest('[data-market-seller]'),listingBtn=e.target.closest('[data-market-listing]'),catBtn=e.target.closest('[data-market-category]'),payoutBtn=e.target.closest('[data-market-payout]'),disputeBtn=e.target.closest('[data-market-dispute]'),refundBtn=e.target.closest('[data-market-refund]');
 try{
  if(sellerBtn){
   await requireAdmin();const id=sellerBtn.dataset.marketSeller,decision=sellerBtn.dataset.decision;
   if(!confirm('Set this seller to '+decision+'?'))return;
   const note=decision==='rejected'||decision==='suspended'?(prompt('Optional admin note:')??''):'';
   sellerBtn.disabled=true;
   const {data,error}=await sb.functions.invoke('admin-management',{body:{action:'review_marketplace_seller',seller_id:id,decision,note}});
   if(error)throw error;if(data?.error)throw Error(data.error);await loadMarketplaceAdmin();
  }else if(listingBtn){
   await requireAdmin();const id=listingBtn.dataset.marketListing,decision=listingBtn.dataset.decision;
   if(!confirm('Set this listing to '+decision+'?'))return;
   const note=decision==='rejected'||decision==='suspended'?(prompt('Reason or moderation note:')??''):'';
   listingBtn.disabled=true;
   const {data,error}=await sb.functions.invoke('admin-management',{body:{action:'moderate_marketplace_listing',listing_id:id,decision,note}});
   if(error)throw error;if(data?.error)throw Error(data.error);await loadMarketplaceAdmin();
  }else if(disputeBtn){
   await requireAdmin();
   const id=disputeBtn.dataset.marketDispute,resolution=disputeBtn.dataset.resolution;
   const note=(prompt('Enter the reason and evidence for this dispute decision (at least 5 characters):')||'').trim();
   if(note.length<5)throw Error('An audit note of at least five characters is required.');
   if(!confirm('Apply dispute outcome: '+resolution.replace(/_/g,' ')+'?'))return;
   disputeBtn.disabled=true;
   const {data,error}=await sb.functions.invoke('admin-management',{body:{action:'resolve_marketplace_dispute',id,resolution,note}});
   if(error)throw error;if(data?.error)throw Error(data.error);
   alert(data?.message||'Dispute resolution saved.');await loadMarketplaceAdmin();
  }else if(refundBtn){
   await requireAdmin();
   const orderItemId=refundBtn.dataset.marketRefund;
   if(!confirm('Confirm the customer refund has already been sent outside GenZBag. This form only records the completed transfer; it does not send or verify money.'))return;
   const method=(prompt('Refund method: enter mobile_money or bank')||'').trim().toLowerCase();
   if(!['mobile_money','bank'].includes(method))throw Error('Choose mobile_money or bank.');
   const reference=(prompt('Enter the actual completed refund transaction reference:')||'').trim();
   if(reference.length<5)throw Error('A completed transfer reference is required.');
   const note=(prompt('Enter an audit note describing the transfer and reconciliation (at least 10 characters):')||'').trim();
   if(note.length<10)throw Error('An audit note of at least 10 characters is required.');
   refundBtn.disabled=true;
   const {data,error}=await sb.functions.invoke('admin-management',{body:{action:'record_marketplace_refund',order_item_id:orderItemId,refund_method:method,external_reference:reference,note}});
   if(error)throw error;if(data?.error)throw Error(data.error);
   alert(data?.message||'Manual refund record saved.');await loadMarketplaceAdmin();
  }else if(payoutBtn){
   await requireAdmin();
   const id=payoutBtn.dataset.marketPayout,status=payoutBtn.dataset.decision;
   const note=status==='rejected'?(prompt('Reason for rejecting this payout request:')||''): '';
   let providerReference='';
   if(status==='paid'){
    if(!confirm('Confirm that the transfer has already been completed outside GenZBag? Only then record it as paid.'))return;
    providerReference=(prompt('Enter the actual mobile-money or bank transaction reference:')||'').trim();
    if(providerReference.length<5)throw Error('A valid completed-payment reference is required.');
   }else if(!confirm('Change this Marketplace payout to '+status.replace(/_/g,' ')+'?'))return;
   payoutBtn.disabled=true;
   const {data,error}=await sb.functions.invoke('admin-management',{body:{action:'review_marketplace_withdrawal',id,status,note,provider_reference:providerReference}});
   if(error)throw error;if(data?.error)throw Error(data.error);
   alert(data?.message||'Marketplace payout updated.');await loadMarketplaceAdmin();
  }else if(catBtn){
   await requireAdmin();const id=catBtn.dataset.marketCategory,rate=Number($('market-rate-'+id).value);
   if(!Number.isFinite(rate)||rate<0||rate>30)throw Error('Commission must be between 0 and 30 percent.');
   catBtn.disabled=true;const {data,error}=await sb.functions.invoke('admin-management',{body:{action:'update_marketplace_commission',category_id:id,commission_rate:rate}});
   if(error)throw error;if(data?.error)throw Error(data.error);await loadMarketplaceAdmin();
  }
 }catch(error){alert('Marketplace action failed: '+(error.message||'Please try again.'));}
});

$('marketAdminProductCategory')?.addEventListener('change',syncMarketplaceProductDelivery);
$('marketAdminProductImage')?.addEventListener('change',()=>{
 const file=$('marketAdminProductImage').files?.[0],preview=$('marketAdminProductPreview');
 if(!preview)return;
 if(!file){preview.hidden=true;preview.removeAttribute('src');return;}
 if(!['image/jpeg','image/png','image/webp'].includes(file.type)||file.size>5*1024*1024){preview.hidden=true;preview.removeAttribute('src');return;}
 preview.src=URL.createObjectURL(file);preview.hidden=false;
});
$('marketAdminProductForm')?.addEventListener('submit',async event=>{
 event.preventDefault();
 const form=event.currentTarget,button=$('marketAdminProductSubmit'),status=$('marketAdminProductStatus');
 const setStatus=(message,isError=false)=>{if(status){status.textContent=message;status.style.color=isError?'#a12e36':'#315b45';}};
 button.disabled=true;button.textContent='Publishing…';setStatus('Checking administrator access and preparing your product…');
 let uploadedPath=null;
 try{
  const user=await requireAdmin();
  const title=$('marketAdminProductTitle').value.trim();
  const description=$('marketAdminProductDescription').value.trim();
  const category=marketplaceAdminCategories.find(c=>c.id===$('marketAdminProductCategory').value);
  const price=Number($('marketAdminProductPrice').value);
  const stockValue=$('marketAdminProductStock').value.trim();
  const stock=stockValue===''?null:Number(stockValue);
  const delivery=$('marketAdminProductDelivery').value;
  const file=$('marketAdminProductImage').files?.[0];
  if(title.length<3||title.length>140)throw Error('Product name must contain 3 to 140 characters.');
  if(description.length<10||description.length>5000)throw Error('Description must contain 10 to 5,000 characters.');
  if(!category)throw Error('Choose an active product category.');
  if(!Number.isSafeInteger(price)||price<=0)throw Error('Enter a valid whole-number price in UGX.');
  if(stock!==null&&(!Number.isSafeInteger(stock)||stock<0))throw Error('Stock quantity must be zero or a positive whole number.');
  const validDelivery=category.listing_type==='physical'?['shipping','collection']:(['digital','learning'].includes(category.listing_type)?['download']:['service_delivery','appointment']);\n  if(!validDelivery.includes(delivery))throw Error('Choose a delivery method supported by this listing category.');
  if(!file)throw Error('Choose a product image.');
  if(!['image/jpeg','image/png','image/webp'].includes(file.type))throw Error('Use a JPEG, PNG or WebP image.');
  if(file.size>5*1024*1024)throw Error('The product image must be 5 MB or smaller.');
  setStatus('Checking your Marketplace store…');
  const {data:existingSeller,error:sellerError}=await sb.from('marketplace_sellers').select('user_id,store_name,status').eq('user_id',user.id).maybeSingle();
  if(sellerError)throw sellerError;
  let seller=existingSeller;
  if(!seller){
   const {data:newSeller,error:createSellerError}=await sb.from('marketplace_sellers').insert({
    user_id:user.id,store_name:'Payruxa Official Store',store_description:'Official Payruxa Marketplace store.',
    country_code:'UG',contact_email:user.email||null,status:'approved',reviewed_by:user.id,
    reviewed_at:new Date().toISOString(),review_note:'Administrator-managed official store.'
   }).select('user_id,store_name,status').single();
   if(createSellerError)throw createSellerError;
   seller=newSeller;
  }
  if(seller.status!=='approved')throw Error('Your Marketplace store "'+seller.store_name+'" is '+seller.status.replace(/_/g,' ')+'. Approve it in Seller applications before publishing products.');
  const extension=file.type==='image/png'?'png':file.type==='image/webp'?'webp':'jpg';
  const randomPart=window.crypto?.randomUUID?.()||Date.now().toString(36)+'-'+Math.random().toString(36).slice(2);
  uploadedPath=user.id+'/'+Date.now()+'-'+randomPart+'.'+extension;
  setStatus('Uploading product image…');
  const {error:uploadError}=await sb.storage.from('marketplace-product-images').upload(uploadedPath,file,{cacheControl:'3600',contentType:file.type,upsert:false});
  if(uploadError)throw uploadError;
  const {data:publicImage}=sb.storage.from('marketplace-product-images').getPublicUrl(uploadedPath);
  setStatus('Publishing product to the Marketplace…');
  const {data:createdListing,error:listingError}=await sb.from('marketplace_listings').insert({
   seller_id:seller.user_id,category_id:category.id,listing_type:category.listing_type,title,description,
   price_amount:price,currency:'UGX',stock_quantity:stock,delivery_type:delivery,
   cover_image_url:publicImage.publicUrl,status:'approved',approved_at:new Date().toISOString(),approved_by:user.id
  }).select('id').single();
  if(listingError){
   await sb.storage.from('marketplace-product-images').remove([uploadedPath]);
   uploadedPath=null;
   throw listingError;
  }
  form.reset();
  $('marketAdminProductPreview').hidden=true;
  $('marketAdminProductPreview').removeAttribute('src');
  syncMarketplaceProductDelivery();
  setStatus('Product published successfully. Listing ID: '+createdListing.id);
  await loadMarketplaceAdmin();
 }catch(error){
  setStatus(error.message||'Product could not be published. Please try again.',true);
 }finally{
  button.disabled=false;button.textContent='Publish product';
 }
});

$('refreshMarketplaceAdmin')?.addEventListener('click',()=>loadMarketplaceAdmin().catch(e=>alert(e.message)));
window.__genzbagLoadMarketplaceAdmin=loadMarketplaceAdmin;
})();