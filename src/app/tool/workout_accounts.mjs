// 시험 전용 로컬 주소와 컨테이너를 고정해 외부 계정으로 실행되는 일을 막는다.
import {execFileSync} from 'node:child_process';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';
const base='http://127.0.0.1:59321';
const config=JSON.parse(execFileSync(process.argv[2]||'supabase',['status','--output','json','--workdir',process.argv[3]||'.']));
assert.equal(config.API_URL,base);
const password=randomUUID()+'Aa1!';
async function request(token,path,body,method=body?'POST':'GET',denied=false){
 const response=await fetch(base+path,{method,redirect:'error',headers:{apikey:config.ANON_KEY,Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify(body)});
 const text=await response.text();
 if(denied){assert.ok([401,403].includes(response.status),String(response.status));return;}
 if(!response.ok) throw Error(path+' '+response.status+' '+JSON.parse(text).message);
 return text?JSON.parse(text):null;
}
async function account(){
 const email=randomUUID()+'@example.com';
 await request(config.SERVICE_ROLE_KEY,'/auth/v1/admin/users',{email,password,email_confirm:true});
 const data=await request(config.ANON_KEY,'/auth/v1/token?grant_type=password',{email,password});
 return {id:data.user.id,token:data.access_token};
}
const coach=await account(), other=await account(), member=await account(), peer=await account();
const center=randomUUID(), profile=randomUUID(), id=randomUUID();
function sql(input){
 execFileSync('docker',['exec','-i','supabase_db_gyman-sets-test','psql','-Xq','-v','ON_ERROR_STOP=1','-U','postgres'],{input});
}
sql(`begin;
insert into centers(id,name) values('${center}','시험 센터');
insert into trainer_profiles(user_id,center_id,name) values ('${coach.id}','${center}','담당'),('${other.id}','${center}','비담당');
insert into member_profiles(id,user_id,name,center_id,created_by_trainer_id,assigned_trainer_id)
values ('${profile}','${member.id}','회원','${center}','${coach.id}','${coach.id}'),(gen_random_uuid(),'${peer.id}','동료','${center}','${coach.id}','${coach.id}');
insert into pt_contracts(member_id,trainer_id,total_sessions,start_date) values ('${profile}','${coach.id}',10,current_date);
commit;`);
const view='/rest/v1/v_trainer_members?select=*&id=eq.'+profile;
assert.deepEqual((await request(coach.token,view)).map(({id})=>({id})),[{id:profile}]);
assert.deepEqual(await request(other.token,view),[]);
const rpc='/rest/v1/rpc/save_workout_sets',url='/rest/v1/self_workout_logs?id=eq.'+id;
const data={p_account:member.id,p_id:id,p_date:'2026-12-30',p_sets:[{exercise:'front',events:5,measured:5,flags:3,manual:0,center:31}]};
await request(member.token,rpc,data,'POST',true);
await request(member.token,'/rest/v1/rpc/accept_required_documents',{p_user:member.id,p_terms:'2026-12-17',p_privacy:'2026-12-23.2',p_terms_accepted:true,p_privacy_accepted:true});
await request(member.token,'/rest/v1/rpc/set_my_sensitive_consent',{p_agree:true,p_version:'2026-08-10',p_expected_revision:0,p_expected_user:member.id});
assert.equal(await request(member.token,rpc,data),id);
await request(member.token,url,{note:'memo'},'PATCH');
data.p_sets[0].center=30;
await request(member.token,rpc,data);
for(const user of [other,peer]) assert.deepEqual(await request(user.token,url),[]);
await request(coach.token,url,{note:'edit'},'PATCH');
await request(coach.token,url,undefined,'DELETE');
await request(peer.token,rpc,data,'POST',true);
for(const user of [member,coach]){
 const rows=await request(user.token,url);
 assert.equal(rows.length,1);
 assert.equal(rows[0].note,'memo');
 assert.deepEqual(rows[0].set_results,data.p_sets);
}
await request(member.token,url,undefined,'DELETE');
assert.deepEqual(await request(coach.token,url),[]);
console.log('시험 계정 4개 로그인, 동의, 재저장, 메모 보존, 접근 제한, 회원 삭제 반영 통과');
