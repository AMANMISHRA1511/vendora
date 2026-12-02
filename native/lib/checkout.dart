import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'api.dart';
import 'design.dart';
import 'forms.dart';

class BookingPage extends StatefulWidget{
 final Api api;final Json pandit,config;final String ceremony;final Json initial;
 const BookingPage({super.key,required this.api,required this.pandit,required this.ceremony,required this.config,this.initial=const {}});
 @override State<BookingPage> createState()=>_BookingPageState();
}
class _BookingPageState extends State<BookingPage>{
 List<Json> slots=[];String selectedDate='',selectedId='',error='';bool loading=false,disposed=false,queued=false;
 int duration=60;
 late final LiveFeed feed;
 String get path=>'/pandits/'+Uri.encodeComponent(str(widget.pandit['id']))+'/slots?duration='+duration.toString();
 List<String> get days=>slots.map((s)=>day(s['start'])).where((d)=>d.isNotEmpty).toSet().toList()..sort();
 int get ceremonyFee=>(object(widget.pandit['service_prices'])[widget.ceremony] as num? ?? widget.pandit['price'] as num? ?? 0).toInt();
 Json? get selected{for(final s in slots){if(str(s['id'])==selectedId)return s;}return null;}
 @override void initState(){super.initState();feed=LiveFeed(widget.api,refresh,(_){ });refresh();feed.start();}
 @override void dispose(){disposed=true;feed.stop();super.dispose();}
 Future<void> refresh()async{
  if(disposed)return;
  if(loading){queued=true;return;}
  setState(()=>loading=true);
  try{final requested=duration;final fresh=records(await widget.api.call(path));if(!mounted||requested!=duration)return;setState((){
   slots=fresh.where((s)=>s['start'] is num&&s['end'] is num&&(s['end']-s['start'])==requested*60).toList();error='';
   if(!days.contains(selectedDate))selectedDate=days.isEmpty?'':days.first;
   if(!slots.any((s)=>s['id']==selectedId&&day(s['start'])==selectedDate))selectedId='';
  });}catch(e){if(mounted)setState(()=>error=e.toString());}
  finally{if(mounted&&!disposed){setState(()=>loading=false);if(queued){queued=false;refresh();}}}
 }
 Future<void> details()async{
  final s=selected;if(s==null)return;
  final d=await Navigator.push<Json>(context,MaterialPageRoute(builder:(_)=>FieldsPage(title:'Ceremony details',fields:const [FieldSpec('venue','Full puja address'),FieldSpec('notes','Special instructions (optional)')],initial:widget.initial,button:'Review booking')));
  if(d==null||!mounted)return;
  try{
   final free=records(await widget.api.call(path));
   if(!mounted)return;
   if(!free.any((r)=>r['id']==s['id'])){setState(()=>error='That slot is no longer available. Choose another time.');await refresh();return;}
   final result=await Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>CheckoutPage(api:widget.api,config:widget.config,title:widget.ceremony,total:ceremonyFee,subtitle:stamp(s['start'])+'\n'+str(d['venue']),payload:{...d,'kind':'appointment','slot_id':s['id'],'ceremony':widget.ceremony,'expected_total':ceremonyFee})));
   if(result==true&&mounted)Navigator.pop(context,true);
  }catch(e){if(mounted)setState(()=>error=e.toString());}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Book a puja')),body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
  const Text('1  Ceremony     2  Date & time     3  Details     4  Payment',style:TextStyle(color:maroon,fontSize:11,fontWeight:FontWeight.bold)),
  const SizedBox(height:12),Card(child:ListTile(leading:const Icon(Icons.event_note,color:maroon),title:Text(widget.ceremony),subtitle:Text(str(widget.pandit['name'])),trailing:Text(money(ceremonyFee)))),
  const SectionTitle('Appointment duration'),Wrap(spacing:8,children:[for(final n in [15,30,45,60,90,120,180])ChoiceChip(key:ValueKey('duration-$n'),label:Text('$n min'),selected:duration==n,onSelected:(_){if(duration==n)return;setState((){duration=n;slots=[];selectedId='';});refresh();})]),
  const SectionTitle('Select date'),if(loading)const LinearProgressIndicator(),if(error.isNotEmpty)EmptyPanel(error),
  if(days.isEmpty&&!loading)const EmptyPanel('No appointment dates are available.'),
  Wrap(spacing:8,runSpacing:8,children:[for(final d in days)ChoiceChip(label:Text(d),selected:d==selectedDate,onSelected:(_){setState((){selectedDate=d;selectedId='';});})]),
  const SectionTitle('Available times · IST'),
  Wrap(spacing:8,runSpacing:8,children:[for(final s in slots.where((s)=>day(s['start'])==selectedDate&&s['end'] is num&&s['start'] is num&&(s['end']-s['start'])==duration*60))ChoiceChip(key:ValueKey('slot-'+str(s['id'])),label:Text(stamp(s['start']).substring(11)),selected:s['id']==selectedId,onSelected:(_){setState(()=>selectedId=str(s['id']));})]),
  if(slots.isEmpty&&!loading)const EmptyPanel('The owner has not added any free time slots.'),
  const SizedBox(height:18),const Text('The server checks availability again at confirmation. Selecting a time does not hold it yet.'),
  const SizedBox(height:12),FilledButton(onPressed:selected==null?null:details,child:const Text('Continue to details')),
  TextButton(onPressed:refresh,child:const Text('Refresh availability')),
 ])));
}
class CheckoutPage extends StatefulWidget{
 final Api api;final Json config,payload;final String title,subtitle;final int total;final String? existingOrder;
 const CheckoutPage({super.key,required this.api,required this.config,required this.title,required this.total,required this.payload,this.subtitle='',this.existingOrder});
 @override State<CheckoutPage> createState()=>_CheckoutPageState();
}
class _CheckoutPageState extends State<CheckoutPage>{
 String mode='',choice='full',error='',resultId='',status='';bool busy=false,attempted=false,notify=false;
 Json manual={},details={};
 Razorpay? gateway;
 List<String> get modes=>paymentModes(widget.config).where((m)=>widget.existingOrder==null||m!='offline').toList();
 String methodLabel(String m)=>m=='online'?'Razorpay · UPI, card, net banking':m=='manual'?'UPI transfer · merchant verifies receipt':'Pay later / on service';
 @override void initState(){
  super.initState();if(modes.isNotEmpty)mode=modes.first;
  if(widget.existingOrder!=null){resultId=widget.existingOrder!;busy=true;restorePayment();}
 }
 Future<void> restorePayment()async{
  try{
   await refreshOrder();
   if(!mounted)return;
   final active=records(details['payments']).where((p)=>['pending','creating','review'].contains(p['status']));
   setState((){attempted=active.isNotEmpty;if(attempted&&active.first['method']=='manual'&&active.first['status']=='pending')manual=active.first;});
  }catch(_){if(mounted)setState((){attempted=true;error='Could not load your payment. Reopen the order to retry.';});}
  finally{if(mounted)setState(()=>busy=false);}
 }
 @override void dispose(){gateway?.clear();super.dispose();}
 Future<void> refreshOrder()async{
  if(resultId.isEmpty)return;
  final r=object(await widget.api.call('/orders/'+Uri.encodeComponent(resultId)));
  if(mounted)setState((){details=r;status=str(r['status'],'pending');});
 }
 Future<void> submit()async{
  if(busy||attempted||!modes.contains(mode))return;
  setState((){busy=true;attempted=true;error='';});
  try{
   final r=object(await widget.api.call(widget.existingOrder==null?'/orders':'/orders/'+Uri.encodeComponent(widget.existingOrder!)+'/pay',body:widget.existingOrder==null?{...widget.payload,'mode':mode,'payment_choice':choice,'notify':notify}:{'mode':mode}));
   if(!mounted)return;
   resultId=str(r['id'],widget.existingOrder??'');if(resultId.isEmpty)throw StateError('Order reference not returned. Check your account.');
   setState((){status=str(r['status'],'pending');manual=object(r['manual']);});
   final options=object(r['checkout']);
   if(options.isNotEmpty){
    if(!str(options['key']).startsWith('rzp_live_'))throw StateError('A live payment gateway is required.');
    final g=Razorpay();gateway=g;
    g.on(Razorpay.EVENT_PAYMENT_SUCCESS,(PaymentSuccessResponse response){verify(response);});
    g.on(Razorpay.EVENT_PAYMENT_ERROR,(PaymentFailureResponse response){if(mounted)setState(()=>error='Payment not confirmed. Check your order before paying again.');});
    g.on(Razorpay.EVENT_EXTERNAL_WALLET,(ExternalWalletResponse response){if(mounted)setState(()=>error='External wallet selected. Check the server payment status.');});
    g.open(options);
   }
   if(options.isEmpty)await refreshOrder();
  }catch(e){if(mounted)setState(()=>error=e.toString());}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> verify(PaymentSuccessResponse r)async{
  if(!mounted||resultId.isEmpty)return;
  setState(()=>busy=true);
  try{
   final d=object(await widget.api.call('/orders/'+Uri.encodeComponent(resultId)+'/verify',body:{'razorpay_payment_id':r.paymentId,'razorpay_order_id':r.orderId,'razorpay_signature':r.signature}));
   if(mounted)setState((){details=d;status=str(d['status'],'pending');error='';});
  }catch(_){if(mounted)setState(()=>error='Payment verification is pending. Check your order; do not pay twice.');}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> manualReference()async{
  final d=await Navigator.push<Json>(context,MaterialPageRoute(builder:(_)=>const FieldsPage(title:'Submit UPI payment reference',fields:[FieldSpec('reference','Bank transaction reference / UTR')],button:'Submit for verification')));
  if(d==null||!mounted)return;
  setState(()=>busy=true);
  try{
   final r=object(await widget.api.call('/orders/'+Uri.encodeComponent(resultId)+'/manual/'+Uri.encodeComponent(str(manual['id'])),body:d));
   if(mounted)setState((){details=r;status=str(r['status'],'pending');manual={};error='Reference submitted. Payment awaits bank verification.';});
  }catch(e){if(mounted)setState(()=>error=e.toString());}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Widget qr(){try{final raw=str(manual['qr']);if(!raw.startsWith('data:image/png;base64,'))return const SizedBox.shrink();final bytes=base64Decode(raw.split(',').last);if(bytes.length>2000000)return const SizedBox.shrink();return Center(child:Image.memory(bytes,width:200,height:200,fit:BoxFit.contain));}catch(_){return const SizedBox.shrink();}}
 Future<void> openUpi()async{
  final uri=Uri(scheme:'upi',host:'pay',queryParameters:{'pa':str(manual['upi_id']),'pn':str(manual['merchant_name']),'am':((manual['amount'] as num)/100).toStringAsFixed(2),'cu':'INR'});
  try{if(!await launchUrl(uri,mode:LaunchMode.externalApplication))throw Exception();}catch(_){if(mounted)setState(()=>error='No compatible UPI application found. Use the merchant QR or UPI ID.');}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Review & payment')),bottomNavigationBar:!attempted?SafeArea(child:Padding(padding:const EdgeInsets.fromLTRB(16,8,16,12),child:FilledButton(onPressed:modes.isEmpty||busy?null:submit,child:const Text('Confirm & continue')))):null,body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
  Card(color:Colors.white,child:Padding(padding:const EdgeInsets.all(18),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Row(children:[Icon(Icons.receipt_long_outlined,color:maroon),SizedBox(width:8),Text('PAYMENT SUMMARY',style:TextStyle(fontWeight:FontWeight.bold,letterSpacing:1,fontSize:11))]),const SizedBox(height:16),Text(widget.title,style:const TextStyle(fontSize:20,fontWeight:FontWeight.w600)),if(widget.subtitle.isNotEmpty)Text(widget.subtitle),const Divider(height:28),const Text('Order total'),Text(money(widget.total),style:const TextStyle(color:maroon,fontSize:32,fontWeight:FontWeight.bold))]))),
  if(!attempted)...[
   const SectionTitle('Payment method'),
   if(modes.isEmpty)const EmptyPanel('No payment method is enabled. Production checkout is unavailable.'),
   for(final m in modes)Card(color:Colors.white,child:RadioListTile<String>(value:m,groupValue:mode,onChanged:busy?null:(v)=>setState(()=>mode=v??''),secondary:Icon(m=='online'?Icons.credit_card:m=='manual'?Icons.qr_code_scanner:Icons.calendar_today_outlined,color:maroon),title:Text(methodLabel(m)),subtitle:Text(m=='online'?'Hosted Razorpay checkout':m=='manual'?'Pay in your UPI app; receipt is checked by the merchant':'Pay according to merchant terms'))),
   if(mode!='offline'&&mode.isNotEmpty&&widget.existingOrder==null)DropdownButtonFormField<String>(initialValue:choice,decoration:const InputDecoration(labelText:'Payment amount'),items:[const DropdownMenuItem(value:'full',child:Text('Full payment')),DropdownMenuItem(value:'advance',child:Text('Advance ('+str(widget.config['advance_percent'])+'%)'))],onChanged:(v)=>setState(()=>choice=v??'full')),
   const Text('Booking updates appear in your free Vedora notification inbox. WhatsApp sharing is optional.'),
   const Text('Only the server can confirm a payment. An order can remain pending until its payment is verified.'),
   const SizedBox(height:14),
  ],
  if(busy)const LinearProgressIndicator(),
  if(error.isNotEmpty)EmptyPanel(error,icon:Icons.info_outline),
  if(resultId.isNotEmpty)...[
   const SectionTitle('Order status'),Card(color:Colors.white,child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Icon(status=='confirmed'?Icons.check_circle_outline:Icons.schedule,color:maroon),const SizedBox(width:8),Expanded(child:Text(status=='confirmed'?'Booking confirmed':status=='pending'?'Awaiting payment verification':status.replaceAll('_',' '),style:const TextStyle(fontWeight:FontWeight.bold,fontSize:16)))]),const SizedBox(height:12),const Text('Order reference'),SelectableText(resultId,style:const TextStyle(fontSize:12)),if(details.isNotEmpty)...[const Divider(),Text('Payment status: '+str(details['payment_status'])),Text('Paid '+money(details['paid'])+' · Balance '+money(details['balance']))]]))),
   if(manual.isNotEmpty)...[
    const SectionTitle('Pay by UPI'),Card(color:Colors.white,child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[const Text('Pay to merchant'),Text(str(manual['merchant_name'],'Vedora'),style:const TextStyle(fontSize:18,fontWeight:FontWeight.bold)),Text(money(manual['amount']),style:const TextStyle(fontSize:28,fontWeight:FontWeight.bold,color:maroon)),if(str(manual['upi_id']).isNotEmpty)...[const SizedBox(height:8),SelectableText(str(manual['upi_id'])),const SizedBox(height:12),FilledButton.icon(onPressed:busy?null:openUpi,icon:const Icon(Icons.account_balance_wallet_outlined),label:const Text('Continue to UPI app'))],qr(),const Divider(),const Text('Already paid? Submit the bank reference. This is a manual transfer, not instant gateway verification.'),const SizedBox(height:12),OutlinedButton(onPressed:busy?null:manualReference,child:const Text('Submit UPI reference'))]))),
   ],
   OutlinedButton(onPressed:busy?null:()async{try{await refreshOrder();}catch(e){if(mounted)setState(()=>error=e.toString());}},child:const Text('Refresh order status')),
  ],
  if(status=='confirmed'&&resultId.isNotEmpty)OutlinedButton.icon(onPressed:()async{final message='Vedora booking confirmed. Reference: '+resultId+'\n'+widget.title+'\n'+widget.subtitle;try{if(!await launchUrl(Uri.https('wa.me','/',{'text':message}),mode:LaunchMode.externalApplication))throw Exception();}catch(_){if(mounted)setState(()=>error='WhatsApp could not be opened.');}},icon:const Icon(Icons.share),label:const Text('Share confirmation on WhatsApp')),
  if(attempted)FilledButton(onPressed:busy?null:()=>Navigator.pop(context,true),child:const Text('View my orders')),
 ])));
}
