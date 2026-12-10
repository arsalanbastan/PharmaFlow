'use strict';
const http=require('node:http'), {randomUUID,randomBytes,timingSafeEqual}=require('node:crypto'), {spawnSync}=require('node:child_process'), assert=require('node:assert/strict');
const db='pharmaflow_writer_queue_test';
const device='api-test-'+randomUUID(), actor='local-api-test', admin=randomBytes(32).toString('hex'), writer=randomBytes(32).toString('hex');
const lit=s=>"convert_from(decode('"+Buffer.from(String(s),'utf8').toString('base64')+"','base64'),'UTF8')";
function sql(query){const r=spawnSync(process.env.PF_PSQL,['-X','-w','-h','127.0.0.1','-p','5432','-U','postgres','-d',db,'-v','ON_ERROR_STOP=1','-Atq'],{input:query+';\n',encoding:'utf8',timeout:30000,windowsHide:true}); if(r.error||r.status!==0)throw Error('LOCAL_SQL_FAILED');return r.stdout.trim();}
function equal(a,b){const x=Buffer.from(a||''),y=Buffer.from(b);return x.length===y.length&&timingSafeEqual(x,y)}
const requestId=randomUUID(), proposal=randomUUID();
const payload={requestId,changes:[{drugId:133,field:'SalesPrice',expected:'505000.0000',newValue:'515000.0000'}]};
const server=http.createServer(async(req,res)=>{const send=(status,v)=>{res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'no-store'});res.end(JSON.stringify(v));};try{
 if(req.method!=='POST'||!['/enqueue-test','/claim','/complete'].includes(req.url))return send(404,{});
 if(!equal(req.headers.authorization,'Bearer '+(req.url==='/enqueue-test'?admin:writer)))return send(401,{});
 let data='';for await(const chunk of req){data+=chunk;if(data.length>8192)return send(413,{});}let b;try{b=JSON.parse(data||'{}')}catch{return send(400,{})}if(!b||typeof b!=='object'||Array.isArray(b))return send(400,{});
 if(req.url==='/enqueue-test'){if(Object.keys(b).length)return send(400,{});return send(200,{id:sql(`SELECT writer_queue_v1.enqueue(${lit(requestId)}::uuid,${lit(device)},${lit(actor)},${lit(JSON.stringify(payload))}::jsonb,ARRAY[${lit(proposal)}])`)});}
 if(req.url==='/claim'){if(Object.keys(b).length)return send(400,{});const lease=randomUUID();const row=sql(`SELECT row_to_json(j) FROM writer_queue_v1.claim(${lit(device)},${lit(lease)}::uuid) j`);return send(200,{job:row?JSON.parse(row):null});}
 if(Object.keys(b).sort().join(',')!=='id,lease,result'||b.id!==requestId||typeof b.lease!=='string'||!/^[0-9a-f-]{36}$/.test(b.lease)||!['APPLIED','ALREADY_APPLIED','BLOCKED','UNKNOWN'].includes(b.result))return send(400,{});
 try{return send(200,{state:sql(`SELECT writer_queue_v1.complete(${lit(b.id)}::uuid,${lit(device)},${lit(b.lease)}::uuid,${lit(b.result)})`)})}catch{return send(409,{error:'COMPLETION_REJECTED'})}
 }catch{return send(500,{error:'LOCAL_TEST_FAILURE'})}});
async function main(){assert.equal(sql('SELECT current_database()'),db);await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(0,'127.0.0.1',resolve)});const url='http://127.0.0.1:'+server.address().port;
 async function call(path,token,body={}){const r=await fetch(url+path,{method:'POST',headers:{authorization:'Bearer '+token,'content-type':'application/json'},body:JSON.stringify(body)});return {status:r.status,body:await r.json()}}
 function pass(s){console.log('PASS | '+s)}
 assert.equal((await call('/claim','invalid')).status,401);assert.equal((await call('/enqueue-test',writer)).status,401);assert.equal((await call('/claim',admin)).status,401);pass('separate API credentials');
 assert.equal((await call('/enqueue-test',admin,{payload})).status,400);pass('arbitrary payload rejected');
 assert.equal((await call('/enqueue-test',admin)).body.id,requestId);assert.equal((await call('/enqueue-test',admin)).body.id,requestId);pass('enqueue and replay');
 const j=(await call('/claim',writer)).body.job;assert.equal(j.id,requestId);assert.deepEqual(j.payload,payload);assert.equal((await call('/claim',writer)).body.job,null);pass('claim and lease');
 assert.equal((await call('/complete',writer,{id:j.id,lease:randomUUID(),result:'APPLIED'})).status,409);pass('wrong lease rejected');
 // Simulate lost acknowledgement by expiring only this isolated fixture lease.
 const mockJournal=new Set([j.id]);sql(`UPDATE writer_queue_v1.job SET lease_until=clock_timestamp()-interval '1 second' WHERE id=${lit(j.id)}::uuid AND device=${lit(device)} AND state='LEASED'`);
 const retry=(await call('/claim',writer)).body.job;assert.equal(retry.id,j.id);assert.equal(retry.attempts,2);assert.deepEqual(retry.payload,j.payload);assert.equal(mockJournal.has(retry.id),true);pass('retry same payload after lost acknowledgement');
 assert.equal((await call('/complete',writer,{id:j.id,lease:j.lease,result:'APPLIED'})).status,409);assert.equal((await call('/complete',writer,{id:retry.id,lease:retry.lease,result:'ALREADY_APPLIED'})).body.state,'APPLIED');assert.equal((await call('/claim',writer)).body.job,null);pass('mock acknowledgement and terminal state');
 assert.equal(sql(`SELECT state FROM writer_queue_v1.job WHERE id=${lit(j.id)}::uuid`),'APPLIED');pass('durable result');console.log('TEST_REQUEST_ID='+j.id);console.log('LOCAL_QUEUE_HTTP_TEST=PASS; REAL_WRITER=NOT_CALLED; ARSEN_WRITE=NONE');
}
main().catch(e=>{console.error('LOCAL_QUEUE_HTTP_TEST=FAILED',e.message);process.exitCode=1}).finally(()=>server.close());