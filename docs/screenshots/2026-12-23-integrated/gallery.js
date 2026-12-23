// 로컬 파일에서도 열 수 있게 화면 목록을 함께 불러온다.
const byId = id => document.getElementById(id);
const category = byId('category');
const search = byId('search');
const popup = byId('preview');
let matches = screens;
let cursor = 0;
for (const group of new Set(screens.map(item => item[0]))) category.add(new Option(group,group));

function openImage(index) {
  cursor = (index + matches.length) % matches.length;
  const [group,title,path] = matches[cursor];
  byId('large').src = path;
  byId('large').alt = title;
  byId('caption').textContent = group+' · '+title;
  byId('place').textContent = (cursor+1)+' / '+matches.length;
  if (!popup.open) popup.showModal();
}
function filterScreens() {
  const q = search.value.toLowerCase().replaceAll(/\s/g,'');
  matches = screens.filter(([group,title]) =>
    (!category.value || category.value===group) && (group+title).toLowerCase().replaceAll(/\s/g,'').includes(q));
  byId('count').textContent = matches.length+'장';
  byId('grid').replaceChildren(...matches.map(([group,title,path],index)=>{
    const button = byId('card').content.firstElementChild.cloneNode(true);
    const image = button.querySelector('img');
    image.src = path;
    button.querySelector('small').textContent = group;
    button.querySelector('b').textContent = title;
    button.onclick = ()=>openImage(index);
    return button;
  }));
  if(!matches.length) byId('grid').textContent = '다른 검색어를 입력해 주세요.';
}
byId('prev').onclick = ()=>openImage(cursor-1);
byId('next').onclick = ()=>openImage(cursor+1);
byId('close').onclick = ()=>popup.close();
popup.onkeydown = event => {
  if(event.key==='ArrowRight') openImage(cursor+1);
  if(event.key==='ArrowLeft') openImage(cursor-1);
};
search.oninput = category.onchange = filterScreens;
filterScreens();
