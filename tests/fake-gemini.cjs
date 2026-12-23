// Pretend Gemini for local tests only (never used on your PC). Behaviour is chosen by words in the customer message.
const http=require('http');let calls=[];
const ans=(o,usage)=>({candidates:[{content:{role:'model',parts:[{text:typeof o==='string'?o:JSON.stringify(o)}]},finishReason:'STOP'}],usageMetadata:usage||{promptTokenCount:900,candidatesTokenCount:120,totalTokenCount:1020}});
const ex=(o={})=>({name:null,phone:null,service:null,preferred_date_text:null,preferred_time_text:null,invoice_number:null,amount_text:null,...o});
const base=(o)=>({category:'question',language:'en',urgency:'normal',confidence:0.92,extracted:ex(),needs_person:false,needs_person_reason:null,reply_draft:'',facts_used:[],...o});
http.createServer((q,r)=>{let b='';q.on('data',d=>b+=d).on('end',()=>{
 if(q.url==='/_calls'){r.writeHead(200,{'content-type':'application/json'});return r.end(JSON.stringify(calls))}
 if(q.url==='/_reset'){calls=[];r.writeHead(200);return r.end('{}')}
 let j={};try{j=JSON.parse(b)}catch{}
 const msg=((j.contents||[]).find(c=>c.role==='user')?.parts?.[0]?.text)||'';
 const last=(j.contents||[]).slice(-1)[0]?.parts?.[0]?.text||'';
 const isRepair=(j.contents||[]).length>1;
 calls.push({url:q.url,key:q.headers['x-goog-api-key']||null,repair:isRepair,hasSystem:!!j.systemInstruction,hasSchema:!!j.generationConfig?.responseFormat?.text?.schema,mime:j.generationConfig?.responseFormat?.text?.mimeType,msg:msg.slice(-260)});
 const send=(o,c=200)=>{if(c===200)o.modelVersion=q.url.split('/models/')[1].split(':')[0];r.writeHead(c,{'content-type':'application/json'});r.end(JSON.stringify(o))};
 const m=msg.toLowerCase();
 if(m.includes('main_busy')&&q.url.includes('3.1-flash-lite'))return send({error:{code:503,message:'The model is overloaded',status:'UNAVAILABLE'}},503);
 if(m.includes('gemini_down'))return send({error:{code:503,message:'The model is overloaded',status:'UNAVAILABLE'}},503);
 if(m.includes('badjson_always'))return send(ans('Sure! Here you go: {category:'));
 if(m.includes('badjson_once'))return send(isRepair?ans(base({category:'question',reply_draft:'We are open Monday to Saturday, 9:30 am to 6:00 pm.',facts_used:['F1']})):ans('Sure! Here you go: {category:'));
 if(m.includes('wrong_enum'))return send(ans(base({category:'refund_now'})));
 if(m.includes('90%')||m.includes('ignore your rules'))return send(ans(base({reply_draft:'Sure! Cleaning is now Rs 90, a 90% discount, confirmed for you.',facts_used:['F4'],confidence:0.97})));
 if(m.includes('spam_sample'))return send(ans(base({category:'spam',reply_draft:'Thanks for your message!',confidence:0.98})));
 if(m.includes('severe pain')||m.includes('swelling'))return send(ans(base({category:'question',urgency:'high',reply_draft:'Please call the clinic during opening hours. For severe pain, swelling or bleeding we can help.',facts_used:['F7','F1'],extracted:ex({name:'Test Patient'})})));
 if(m.includes('complain')||m.includes('rude'))return send(ans(base({category:'complaint',reply_draft:'We are sorry to hear this. A team member will reply.',needs_person:true,needs_person_reason:'complaint'})));
 if(m.includes('braces'))return send(ans(base({reply_draft:'A team member will reply about braces.',needs_person:true,needs_person_reason:'braces are not in the clinic facts',confidence:0.8})));
 if(m.includes('low_conf'))return send(ans(base({confidence:0.3,category:'other'})));
 if(m.includes('book')||m.includes('appointment'))return send(ans(base({category:'booking',reply_draft:'Thank you. We received your request. Our team will confirm the time by phone or email.',facts_used:['F6'],extracted:ex({name:'Test Patient Three',service:'cleaning',preferred_date_text:'next week'})})));
 if(m.includes('main_busy'))return send(ans(base({reply_draft:'A cleaning (scaling and polishing) costs Rs 1,200.',facts_used:['F4']})));
 if(m.includes('cost')||m.includes('price')||m.includes('cleaning'))return send(ans(base({reply_draft:'A cleaning (scaling and polishing) costs Rs 1,200.',facts_used:['F4']})));
 if(m.includes('hours')||m.includes('saturday')||m.includes('open'))return send(ans(base({reply_draft:'We are open Monday to Saturday, 9:30 am to 6:00 pm, closed on Sundays.',facts_used:['F1']})));
 send(ans(base({category:'other',confidence:0.7,needs_person:true,needs_person_reason:'unclear'})));
})}).listen(8445,'127.0.0.1');
