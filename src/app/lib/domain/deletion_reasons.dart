// 회원이 선택하는 문구와 서비스 운영자가 읽는 사유가 달라지지 않게 한 곳에서 관리한다.
const List<({String code, String label})> deletionReasons = [
  (code: 'not_using', label: '더 이상 이용하지 않아요'),
  (code: 'switched', label: '다른 센터/앱으로 옮겼어요'),
  (code: 'privacy', label: '개인정보가 걱정돼요'),
  (code: 'inconvenient', label: '사용이 불편해요'),
  (code: 'etc', label: '기타'),
];
