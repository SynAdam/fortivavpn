// Written by browser/tool/dates.mjs. Do not edit; run the tool.
//
// How the app writes a date in each language: the yMMMd pattern and the
// short month names of the intl package 0.20.3 (pubspec.lock), which
// are CLDR data used under the Unicode License V3 (its notice is in
// THIRD-PARTY-NOTICES.md), and for Persian the app's Iranian months
// (lib/utils/app_date.dart).
export const INTL_VERSION = "0.20.3";
export const DATES = {
 en: {"pattern":"MMM d, y","months":["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"]},
 ar: {"pattern":"d MMM y","months":["يناير","فبراير","مارس","أبريل","مايو","يونيو","يوليو","أغسطس","سبتمبر","أكتوبر","نوفمبر","ديسمبر"]},
 bn: {"pattern":"d MMM, y","months":["জানু","ফেব","মার্চ","এপ্রি","মে","জুন","জুল","আগ","সেপ","অক্টো","নভে","ডিসে"]},
 de: {"pattern":"d. MMM y","months":["Jan.","Feb.","März","Apr.","Mai","Juni","Juli","Aug.","Sept.","Okt.","Nov.","Dez."]},
 es: {"pattern":"d MMM y","months":["ene","feb","mar","abr","may","jun","jul","ago","sept","oct","nov","dic"]},
 fa: {"calendar":"persian","pattern":"d MMM y","months":["فروردین","اردیبهشت","خرداد","تیر","مرداد","شهریور","مهر","آبان","آذر","دی","بهمن","اسفند"]},
 fr: {"pattern":"d MMM y","months":["janv.","févr.","mars","avr.","mai","juin","juil.","août","sept.","oct.","nov.","déc."]},
 hi: {"pattern":"d MMM y","months":["जन॰","फ़र॰","मार्च","अप्रैल","मई","जून","जुल॰","अग॰","सित॰","अक्टू॰","नव॰","दिस॰"]},
 id: {"pattern":"d MMM y","months":["Jan","Feb","Mar","Apr","Mei","Jun","Jul","Agu","Sep","Okt","Nov","Des"]},
 ja: {"pattern":"y年M月d日","months":["1月","2月","3月","4月","5月","6月","7月","8月","9月","10月","11月","12月"]},
 ko: {"pattern":"y년 MMM d일","months":["1월","2월","3월","4월","5월","6월","7월","8월","9월","10월","11월","12월"]},
 pt: {"pattern":"d 'de' MMM 'de' y","months":["jan.","fev.","mar.","abr.","mai.","jun.","jul.","ago.","set.","out.","nov.","dez."]},
 ru: {"pattern":"d MMM y 'г'.","months":["янв.","февр.","мар.","апр.","мая","июн.","июл.","авг.","сент.","окт.","нояб.","дек."]},
 tr: {"pattern":"d MMM y","months":["Oca","Şub","Mar","Nis","May","Haz","Tem","Ağu","Eyl","Eki","Kas","Ara"]},
 uk: {"pattern":"d MMM y 'р'.","months":["січ.","лют.","бер.","квіт.","трав.","черв.","лип.","серп.","вер.","жовт.","лист.","груд."]},
 ur: {"pattern":"d MMM، y","months":["جنوری","فروری","مارچ","اپریل","مئی","جون","جولائی","اگست","ستمبر","اکتوبر","نومبر","دسمبر"]},
 uz: {"pattern":"d-MMM, y","months":["yan","fev","mar","apr","may","iyn","iyl","avg","sen","okt","noy","dek"]},
 vi: {"pattern":"d MMM, y","months":["thg 1","thg 2","thg 3","thg 4","thg 5","thg 6","thg 7","thg 8","thg 9","thg 10","thg 11","thg 12"]},
 zh: {"pattern":"y年M月d日","months":["1月","2月","3月","4月","5月","6月","7月","8月","9月","10月","11月","12月"]},
};
