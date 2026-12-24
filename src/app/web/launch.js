// 첫 화면이 그려지는 즉시 앱을 사용할 수 있도록 시작 시간에 고정 지연을 두지 않는다.
(() => {
  const launch = document.getElementById('launch');
  const help = document.getElementById('launch-help');
  const retry = () => { help.hidden = false; };
  const onError = event => {
    if (event.target instanceof HTMLScriptElement) retry();
  };
  const wait = window.setTimeout(retry, 15000);
  window.addEventListener('error', onError, true);
  help.querySelector('button').addEventListener('click', () => location.reload());
  window.addEventListener('flutter-first-frame', () => {
    clearTimeout(wait);
    window.removeEventListener('error', onError, true);
    launch.remove();
  }, { once: true });
})();
