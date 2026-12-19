import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

@JS('URL.createObjectURL')
external String _createObjectURL(JSObject blob);

@JS('URL.revokeObjectURL')
external void _revokeObjectURL(String url);

@JS('Blob')
extension type _Blob._(JSObject _) implements JSObject {
  external factory _Blob(JSArray<JSAny> parts, JSObject options);
}

extension type _Location._(JSObject _) implements JSObject {
  external set href(String value);
}

extension type _Document._(JSObject _) implements JSObject {
  external void open();
  external void write(String text);
  external void close();
  external set title(String value);
}

extension type _Popup._(JSObject _) implements JSObject {
  external bool get closed;
  external _Document get document;
  external _Location get location;
  external void close();
  external void focus();
}

extension type _Win._(JSObject _) implements JSObject {
  external _Popup? open(String url, String name, String features);
}

extension type _Screen._(JSObject _) implements JSObject {
  external int get availWidth;
  external int get availHeight;
  external int get availLeft;
  external int get availTop;
}

extension type _Global._(JSObject _) implements JSObject {
  external _Screen get screen;
}

@JS('TodoPreviewNav')
external set _todoPreviewNav(JSFunction? handler);

@JS('TodoPreviewAction')
external set _todoPreviewAction(JSFunction? handler);

_Popup? _popup;
String? _blobUrl;

bool webPreviewPopupOpen() => _popup != null && !_popup!.closed;

void setWebPreviewNavHandler(void Function(int dir)? handler) {
  _todoPreviewNav =
      handler == null ? null : ((num dir) => handler(dir.toInt())).toJS;
}

void setWebPreviewActionHandler(void Function(String action)? handler) {
  _todoPreviewAction =
      handler == null ? null : ((String action) => handler(action)).toJS;
}

void webPreviewActionDone(String message) {
  final popup = _popup;
  if (popup == null || popup.closed || message.isEmpty) {
    return;
  }
  final obj = popup as JSObject;
  if (!obj.has('TodoMenuDone')) {
    return;
  }
  obj.callMethod('TodoMenuDone'.toJS, message.toJS);
}

String _centeredFeatures(int width, int height) {
  final screen = (globalContext as _Global).screen;
  final left = screen.availLeft + ((screen.availWidth - width) / 2).round();
  final top = screen.availTop + ((screen.availHeight - height) / 2).round();
  return 'popup,width=$width,height=$height,left=$left,top=$top';
}

String _escapeTitle(String title) => title
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

void openWebPreviewPopup(
  Uint8List bytes,
  int width,
  int height,
  String title, {
  int index = 0,
  int total = 1,
}) {
  final win = globalContext as _Win;
  final features = _centeredFeatures(width, height);
  final existing = _popup;
  final popup = (existing != null && !existing.closed
          ? existing
          : win.open('', 'todo_image_preview', features)) ??
      win.open('', 'todo_image_preview', features)!;
  _popup = popup;
  final oldUrl = _blobUrl ?? '';
  final options = (<String, String>{'type': 'image/png'}).jsify() as JSObject;
  final blob = _Blob(<JSAny>[bytes.toJS].toJS, options);
  _blobUrl = _createObjectURL(blob);
  final navChrome = total > 1
      ? '<button id="prev" class="nav"${index <= 0 ? ' disabled' : ''}'
          ' onclick="g(-1)">&#10094;</button>'
          '<button id="next" class="nav"${index >= total - 1 ? ' disabled' : ''}'
          ' onclick="g(1)">&#10095;</button>'
          '<div id="cnt">${index + 1}/$total</div>'
      : '';
  final chrome = '$navChrome'
      '<div id="menu">'
      '<button data-a="copy">复制</button>'
      '<button data-a="quickSave">保存</button>'
      '${total > 1 ? '<button data-a="quickSaveAll">保存全部图片</button>' : ''}'
      '<button data-a="save">另存为</button>'
      '<button data-a="delete" class="danger">删除</button>'
      '</div>'
      '<div id="toast"></div>';
  final doc = popup.document;
  doc.open();
  doc.write(
    '<!DOCTYPE html><html><head><meta charset="utf-8">'
    '<title>${_escapeTitle(title)}</title>'
    '<style>html,body{margin:0;height:100%;background:#111;overflow:hidden}'
    'body{display:flex;align-items:center;justify-content:center}'
    'img{max-width:100%;max-height:100%;object-fit:contain;'
    'transform-origin:center center;cursor:grab;user-select:none;'
    '-webkit-user-drag:none}'
    '.nav{position:fixed;top:50%;transform:translateY(-50%);width:44px;'
    'height:44px;border:0;border-radius:50%;background:rgba(0,0,0,.35);'
    'color:#fff;font-size:22px;padding:0;cursor:pointer;display:flex;'
    'align-items:center;justify-content:center}'
    '.nav:disabled{opacity:.3;cursor:default}'
    '#prev{left:12px}#next{right:12px}'
    '#cnt{position:fixed;left:50%;bottom:12px;transform:translateX(-50%);'
    'background:rgba(0,0,0,.35);color:rgba(255,255,255,.7);'
    'font:13px sans-serif;padding:4px 10px;border-radius:12px}'
    '#menu{display:none;position:fixed;z-index:10;min-width:140px;'
    'background:#2b2b2e;border:1px solid #4a4a4f;border-radius:8px;'
    'padding:4px;box-shadow:0 4px 16px rgba(0,0,0,.5)}'
    '#menu button{display:block;width:100%;text-align:left;background:none;'
    'border:0;color:#eee;font:14px sans-serif;padding:8px 12px;'
    'border-radius:6px;cursor:pointer}'
    '#menu button:hover{background:rgba(255,255,255,.08)}'
    '#menu button.danger{color:#ef5350}'
    '#toast{display:none;position:fixed;left:50%;bottom:48px;'
    'transform:translateX(-50%);background:#323232;color:#fff;'
    'font:14px sans-serif;padding:10px 16px;border-radius:8px;z-index:20}'
    '</style></head>'
    '<body><img id="im" src="$_blobUrl" alt="" draggable="false">'
    '$chrome'
    '<script>var im=document.getElementById("im");'
    'var s=1,tx=0,ty=0,drag=null;'
    'function ap(){im.style.transform="translate("+tx+"px,"+ty+"px)"'
    '+" scale("+s+")";im.style.cursor=drag?"grabbing":(s>1?"grab":"default")}'
    'function g(n){try{window.opener.TodoPreviewNav(n)}catch(e){}}'
    'addEventListener("wheel",function(e){e.preventDefault();'
    'var r=im.getBoundingClientRect();'
    'var cx=e.clientX-(r.left+r.width/2),cy=e.clientY-(r.top+r.height/2);'
    'var ns=Math.min(5,Math.max(1,s*Math.exp(-e.deltaY*0.002)));'
    'tx-=cx*(ns/s-1);ty-=cy*(ns/s-1);s=ns;'
    'if(s===1){tx=0;ty=0}ap()},{passive:false});'
    'im.addEventListener("mousedown",function(e){if(s<=1||e.button!==0)return;'
    'e.preventDefault();drag={x:e.clientX-tx,y:e.clientY-ty};ap()});'
    'addEventListener("mousemove",function(e){if(!drag)return;'
    'tx=e.clientX-drag.x;ty=e.clientY-drag.y;ap()});'
    'addEventListener("mouseup",function(){drag=null;ap()});'
    'im.addEventListener("dblclick",function(){s=1;tx=0;ty=0;ap()});'
    'var menu=document.getElementById("menu"),toastEl=document.getElementById("toast");'
    'var acting=false,menuOpen=false,pressTimer=null,toastTimer=null;'
    'function hideMenu(){menu.style.display="none";menuOpen=false}'
    'function showMenuAt(x,y){menu.style.display="block";'
    'var r=menu.getBoundingClientRect();'
    'menu.style.left=Math.max(4,Math.min(x,innerWidth-r.width-4))+"px";'
    'menu.style.top=Math.max(4,Math.min(y,innerHeight-r.height-4))+"px";'
    'menuOpen=true}'
    'window.TodoMenuDone=function(msg){acting=false;if(!msg)return;'
    'toastEl.textContent=msg;toastEl.style.display="block";'
    'if(toastTimer)clearTimeout(toastTimer);'
    'toastTimer=setTimeout(function(){toastEl.style.display="none"},2500)};'
    'function runAction(a){if(acting)return;hideMenu();acting=true;'
    'toastEl.style.display="none";'
    'try{window.opener.TodoPreviewAction(a)}catch(e){acting=false}}'
    'menu.addEventListener("click",function(e){'
    'var b=e.target.closest("button");if(b)runAction(b.dataset.a)});'
    'addEventListener("contextmenu",function(e){e.preventDefault();'
    'showMenuAt(e.clientX,e.clientY)});'
    'addEventListener("pointerdown",function(e){'
    'if(menuOpen&&!menu.contains(e.target))hideMenu();'
    'if(e.pointerType==="touch"){var x=e.clientX,y=e.clientY;'
    'pressTimer=setTimeout(function(){showMenuAt(x,y)},500)}});'
    'addEventListener("pointermove",function(){'
    'if(pressTimer){clearTimeout(pressTimer);pressTimer=null}});'
    'addEventListener("pointerup",function(){'
    'if(pressTimer){clearTimeout(pressTimer);pressTimer=null}});'
    'addEventListener("pointercancel",function(){'
    'if(pressTimer){clearTimeout(pressTimer);pressTimer=null}});'
    'addEventListener("keydown",function(e){'
    'if(e.key==="Escape"){if(menuOpen){hideMenu();return}window.close()}'
    'else if(e.key==="ArrowLeft"){var b=document.getElementById("prev");'
    'if(b&&!b.disabled)b.click()}'
    'else if(e.key==="ArrowRight"){var b=document.getElementById("next");'
    'if(b&&!b.disabled)b.click()}'
    '});</script></body></html>',
  );
  doc.close();
  doc.title = title;
  popup.focus();
  if (oldUrl.isNotEmpty) {
    _revokeObjectURL(oldUrl);
  }
}

void closeWebPreviewPopup() {
  final popup = _popup;
  _popup = null;
  if (popup != null && !popup.closed) {
    popup.close();
  }
  final url = _blobUrl ?? '';
  _blobUrl = null;
  if (url.isNotEmpty) {
    _revokeObjectURL(url);
  }
}