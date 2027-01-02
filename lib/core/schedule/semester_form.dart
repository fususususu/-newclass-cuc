import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

String? academicYear(String text) {
  final m = RegExp(r'((?:19|20)\d\d)\s*[-—–－/]\s*((?:19|20)\d\d)').firstMatch(text);
  if(m==null||int.parse(m[2]!)!=int.parse(m[1]!)+1)return null;
  return '${m[1]}-${m[2]}';
}
String? termNumber(String text){
 final match=RegExp(r'^(?:第)?\s*([12一二])\s*(?:学期)?$').firstMatch(text.trim());
 if(match==null)return null;
 return const {'一':'1','二':'2'}[match[1]]??match[1];
}
bool validSemester(String value)=>RegExp(r'^\d{4}-\d{4}-[12]$').hasMatch(value)&&academicYear(value)!=null;
String adjacentSemester(String value,int offset){
 if(!validSemester(value))throw const FormatException('请先确认当前学期');
 final index=int.parse(value.substring(0,4))*2+int.parse(value.substring(10))-1+offset;
 final year=index~/2;
 return '$year-${year+1}-${index%2+1}';
}

class SemesterForm{
 SemesterForm(this.doc);
 factory SemesterForm.parse(String body)=>SemesterForm(html.parse(body));
 final Document doc;
 Element? _field(RegExp pattern)=>doc.querySelectorAll('select[name]').where((s)=>pattern.hasMatch(s.attributes['name']!.split(r'$').last)).firstOrNull;
 late final year=_field(RegExp(r'^(?:ddl|drop)?(?:xn|xnd|year)$',caseSensitive:false));
 late final term=_field(RegExp(r'^(?:ddl|drop)?(?:xq|xqd|term|semester)$',caseSensitive:false));
 static String _value(Element option)=>option.attributes['value']??option.text.trim();
 static Element? _selected(Element? field)=>field?.querySelector('option[selected]')??field?.querySelector('option');
 static String? _year(Element? o)=>o==null?null:academicYear(o.text)??academicYear(_value(o));
 static String? _term(Element? o)=>o==null?null:termNumber(o.text)??termNumber(_value(o));
 String? get selected{
   final y=_year(_selected(year)),t=_term(_selected(term));
   return y==null||t==null?null:'$y-$t';
 }
 String get semester{
   final text=doc.body?.text??'';
   final m=RegExp(r'(\d{4}\s*[-—–－/]\s*\d{4})\s*学年(?:度)?\s*第?\s*([12一二])\s*学期').firstMatch(text);
   final title=m==null||academicYear(m[1]!)==null?null:'${academicYear(m[1]!)}-${termNumber(m[2]!)}';
   if(title!=null && selected!=null && title!=selected)throw const FormatException('课表标题与所选学期不同，请稍后重试');
   return selected??title??'';
 }
 Map<String,String> change(String target){
  if(!validSemester(target)||year==null||term==null||selected==null)throw const FormatException('教务页未提供可用的学期选择');
  final y=target.substring(0,9),t=target.substring(10);
  final yo=year!.querySelectorAll('option').where((o)=>_year(o)==y).firstOrNull;
  final to=term!.querySelectorAll('option').where((o)=>_term(o)==t).firstOrNull;
  if(yo==null||to==null)throw const FormatException('教务系统尚未开放该学期');
  final isYear=_year(_selected(year))!=y;
  final fields=<String,String>{
   for(final e in doc.querySelectorAll('input[type=hidden][name]'))e.attributes['name']!:e.attributes['value']??'',
   for(final s in doc.querySelectorAll('select[name]'))if(_selected(s)!=null)s.attributes['name']!:_value(_selected(s)!),
   '__EVENTTARGET':(isYear?year:term)!.attributes['name']!,
   '__EVENTARGUMENT':'',
   year!.attributes['name']!:_value(yo),
   if(!isYear)term!.attributes['name']!:_value(to),
  };
  return fields;
 }
}
