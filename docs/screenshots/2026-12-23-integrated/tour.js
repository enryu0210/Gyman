// 공개 서버와 로그인 없이 같은 흐름을 반복할 수 있는 화면 해설이다.
const steps = [
  ['02-trainer/04-home','트레이너의 하루','오늘 수업부터 살펴볼까요?','트레이너 홈에서 오늘 만날 회원과 먼저 처리할 예약 요청을 확인해요.'],
  ['02-trainer/10-add-member','회원 등록','처음 온 회원을 등록해요','회원과 정보를 확인한 뒤 등록해요. 회원은 받은 초대 코드로 자신의 계정을 연결할 수 있어요.'],
  ['01-access/07-reconsent','회원 동의','바뀐 약관을 확인해요','필수 문서 두 개를 따로 확인해요. 건강정보나 AI 사용에 대한 기존 선택은 그대로 남아요.'],
  ['03-member/04-request','회원 예약','회원이 시간을 골라요','회원은 예약 가능한 시간 중 원하는 수업을 신청해요.'],
  ['02-trainer/07b-approval','예약 승인','트레이너가 예약을 확정해요','내일 수업이 오전 9시 이후 확정돼도 안내 초안이 준비돼요. 시간을 옮기면 예전 초안은 취소돼요.'],
  ['02-trainer/18-draft','안내 검수','보내기 전 문구를 읽어 봐요','초안에 적힌 수업 시간과 문구를 확인해요. 트레이너가 검수하고 발송해야 회원에게 보여요.'],
  ['02-trainer/15c-copy-record','수업 기록','지난 기록을 불러와요','직전 수업의 운동을 복사해 오늘 바뀐 부분만 고칠 수 있어요.'],
  ['02-trainer/16-sets','세트 입력','오늘 한 운동을 남겨요','무게와 횟수를 지난번과 비교해 보고 수업을 저장해요. 이때까지 걸린 시간이 7일 측정 대상이에요.'],
  ['03-member/05-records','회원 복습','회원이 직접 복습해요','회원은 수업에서 한 운동을 다시 보고 혼자 한 운동도 따로 기록할 수 있어요.'],
  ['08-handover/05-conflict','담당자 변경','다음 담당자의 일정도 확인해요','새 담당자의 다른 수업이나 쉬는 시간과 겹치는 예약을 먼저 조정해요.'],
  ['08-handover/06-confirm','인수인계','수업은 이어서 진행해요','계약과 남은 횟수, 수업 기록과 예약은 유지해요. 이전 담당자의 개인 메모와 과거 대화는 새 담당자에게 보이지 않아요.'],
  ['09-settlement/04-items','정산','계약 판매와 수업을 구분해요','계약을 판매한 트레이너와 실제 수업을 진행한 트레이너가 달라도 각자의 실적을 확인할 수 있어요.'],
  ['13-payments/05-refund','수납과 환불','환불까지 반영해서 확인해요','예를 들어 30만 원을 받고 5만 원을 돌려주면 남는 수납액은 25만 원이에요.'],
  ['11-monthly-report/02-summary','월간 리포트','센터의 한 달을 정리해요','센터 관리자는 회원과 트레이너별 내역을 확인하고 엑셀로 저장할 수 있어요. 7일 측정 도구에서는 기록률과 입력 시간을 직접 확인할 수 있어요.'],
];
const get = id => document.getElementById(id);
const step = get('step');
steps.forEach((item,i)=>step.add(new Option((i+1)+' / '+steps.length+'  ·  '+item[1],i)));
function setZoom(enlarge){
  get('zoom').setAttribute('aria-pressed',String(enlarge));
  get('zoom').setAttribute('aria-label',enlarge?'원래 크기로':'화면 확대');
}
get('zoom').onclick=()=>setZoom(get('zoom').getAttribute('aria-pressed')==='false');
function go(index){
  setZoom(false);
  const [path,label,title,story] = steps[index];
  step.selectedIndex = index;
  get('headline').textContent = title;
  get('story').textContent = story;
  get('example').src = path+'.png';
  get('example').alt = label+' 화면';
  get('bar').max = steps.length;
  get('bar').value = index+1;
  get('back').disabled = index===0;
  get('forward').textContent = index===steps.length-1 ? '7일 측정 열기' : '다음 · '+steps[index+1][1]+' →';
}
step.onchange = ()=>go(step.selectedIndex);
get('back').onclick = ()=>go(step.selectedIndex-1);
get('forward').onclick = ()=>{
  if(step.selectedIndex===steps.length-1) location.href='pilot.html';
  else go(step.selectedIndex+1);
};
go(0);
