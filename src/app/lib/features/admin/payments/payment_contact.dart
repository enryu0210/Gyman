import '../../../core/util/date_format_ko.dart';

enum ContactChannel {
  phone('전화'),
  text('문자'),
  chat('메신저'),
  visit('대면');

  const ContactChannel(this.label);
  final String label;
}

enum ContactResult {
  reached('연락 완료'),
  missed('부재·미응답');

  const ContactResult(this.label);
  final String label;
}

class PaymentContact {
  PaymentContact.fromJson(Map<String, dynamic> data)
    : id = data['id'],
      date = DateTime.parse(data['date']),
      channel = ContactChannel.values.byName(data['channel']),
      result = ContactResult.values.byName(data['result']),
      promised = DateTime.tryParse(data['promised'] ?? ''),
      followUp = DateTime.tryParse(data['follow_up'] ?? ''),
      note = data['note'] ?? '',
      author = data['author'] ?? '';

  final String id, note, author;
  final DateTime date;
  final DateTime? promised, followUp;
  final ContactChannel channel;
  final ContactResult result;
  String get summary =>
      '${formatKoreanDate(date)} · ${channel.label} · ${result.label}';
}

class ContactChange {
  ContactChange.record({
    required DateTime date,
    required ContactChannel channel,
    required ContactResult result,
    required String note,
    DateTime? promised,
    DateTime? followUp,
  }) : params = {
         'p_action': 'record',
         'p_date': formatKoreanDate(date),
         'p_channel': channel.name,
         'p_result': result.name,
         'p_note': note.trim(),
         'p_promised': promised == null ? null : formatKoreanDate(promised),
         'p_follow_up': followUp == null ? null : formatKoreanDate(followUp),
       };

  ContactChange.cancel(String id)
    : params = {'p_action': 'void', 'p_contact_id': id};
  final Map<String, dynamic> params;
}
