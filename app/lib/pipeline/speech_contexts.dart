/// Speech-context phrase hints for cloud ASR — bias recognition toward expected
/// words so proper nouns and domain terms aren't mis-heard (e.g. the show name
/// "อีซี่ไทย" came out as "good stuff"). Google Speech-to-Text uses these to
/// favour known phrases. Thai is the priority language (hardest to recognize);
/// other languages return [] for now (their recognition is already strong).
///
/// Keep lists focused on high-value travel vocabulary — over-stuffing dilutes the
/// bias. Source language is matched by mtCode so regional variants share a list.
library;

import '../languages.dart';

/// Phrase hints for [code]'s recognizer, or empty if none curated.
List<String> speechContextsFor(String code) {
  final String mt = languageFor(code).mtCode;
  return _byLang[mt] ?? const <String>[];
}

const Map<String, List<String>> _byLang = {
  'th': _thai,
};

/// Curated Thai travel/everyday vocabulary + Thai place names + brand terms.
const List<String> _thai = [
  // Brand / show
  'อีซี่ไทย', 'Easy Thai', 'ตอนที่ 2',
  // Greetings & courtesy
  'สวัสดีครับ', 'สวัสดีค่ะ', 'ขอบคุณครับ', 'ขอบคุณค่ะ', 'ขอโทษครับ', 'ขอโทษค่ะ',
  'ไม่เป็นไร', 'ยินดีต้อนรับ', 'ขอต้อนรับ', 'นะครับ', 'นะคะ',
  // Vlog / interview phrases
  'ไปดูกันเลย', 'ไปกันเลย', 'ไปดูกันเลยครับ', 'วันนี้เราจะมา', 'สัมภาษณ์', 'ชาวบ้าน',
  'นักท่องเที่ยว', 'ท่องเที่ยว', 'ไปเที่ยว', 'ลาพักร้อน', 'วันหยุด', 'ที่เที่ยว',
  'สถานที่ท่องเที่ยว', 'แนะนำ', 'รีวิว',
  // Bangkok & areas
  'กรุงเทพ', 'กรุงเทพมหานคร', 'สวนสันติชัยปราการ', 'ป้อมพระสุเมรุ', 'ถนนข้าวสาร',
  'เยาวราช', 'สยาม', 'สยามพารากอน', 'อโศก', 'สุขุมวิท', 'สีลม', 'สาทร', 'จตุจักร',
  'เกาะรัตนโกสินทร์', 'พระบรมมหาราชวัง', 'วัดพระแก้ว', 'วัดอรุณ', 'วัดโพธิ์',
  // Provinces & destinations
  'เชียงใหม่', 'เชียงราย', 'ภูเก็ต', 'พัทยา', 'อยุธยา', 'หัวหิน', 'กระบี่', 'เกาะสมุย',
  'เกาะพะงัน', 'เกาะเต่า', 'อุดรธานี', 'ขอนแก่น', 'นครราชสีมา', 'โคราช', 'หาดใหญ่',
  'สุโขทัย', 'กาญจนบุรี', 'เพชรบุรี', 'ประจวบคีรีขันธ์', 'ระยอง', 'ชลบุรี', 'เลย',
  // Transport
  'สนามบิน', 'สนามบินสุวรรณภูมิ', 'สนามบินดอนเมือง', 'รถไฟฟ้า', 'บีทีเอส', 'เอ็มอาร์ที',
  'รถไฟ', 'สถานีรถไฟ', 'รถทัวร์', 'รถตู้', 'รถเมล์', 'แท็กซี่', 'ตุ๊กตุ๊ก',
  'วินมอเตอร์ไซค์', 'เรือ', 'ท่าเรือ', 'สถานี', 'ป้ายรถเมล์',
  // Food & drink
  'ร้านอาหาร', 'อาหาร', 'อาหารไทย', 'ข้าว', 'ข้าวผัด', 'ก๋วยเตี๋ยว', 'ผัดไทย',
  'ต้มยำกุ้ง', 'ส้มตำ', 'ผัดกะเพรา', 'แกงเขียวหวาน', 'มะม่วงข้าวเหนียว', 'น้ำเปล่า',
  'กาแฟ', 'ชาเย็น', 'เผ็ด', 'ไม่เผ็ด', 'อร่อย', 'อาหารเจ', 'มังสวิรัติ', 'ตลาดนัด',
  'ตลาดน้ำ', 'สตรีทฟู้ด',
  // Money, shopping, lodging
  'โรงแรม', 'ที่พัก', 'เกสต์เฮาส์', 'รีสอร์ท', 'ห้องพัก', 'ห้องน้ำ', 'ราคา', 'เท่าไหร่',
  'บาท', 'เงินสด', 'ตู้เอทีเอ็ม', 'ตลาด', 'ร้านสะดวกซื้อ', 'เซเว่น', 'ห้างสรรพสินค้า',
  // Directions & time
  'ที่ไหน', 'ตรงไหน', 'ทางไหน', 'เลี้ยวซ้าย', 'เลี้ยวขวา', 'ตรงไป', 'ใกล้', 'ไกล',
  'วันนี้', 'พรุ่งนี้', 'เมื่อวาน', 'ตอนเช้า', 'ตอนบ่าย', 'ตอนเย็น', 'กี่โมง',
  // Numbers / counters
  'หนึ่ง', 'สอง', 'สาม', 'สี่', 'ห้า', 'หก', 'เจ็ด', 'แปด', 'เก้า', 'สิบ', 'ร้อย', 'พัน',
];
