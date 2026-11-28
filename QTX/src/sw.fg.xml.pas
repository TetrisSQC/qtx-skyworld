unit sw.fg.xml;

// 1:1 port of NativeJS/src/fg/xml.js
// A small, forgiving XML reader for FlightGear's property and JSBSim/YASim
// files: elements, attributes and text; comments, CDATA, processing
// instructions and doctypes are skipped. (DOMParser would refuse some of the
// collection's files over a stray character, and is not there in node tests.)
//
// Elements are JS objects { tag, attrs: {}, children: [], text } (TXml types them);
// the source is handled as a JS string (0-based indexOf/slice, as the original).

interface

uses
  qtx.sysutils, sw.js;

type
  TXml = class external 'Object'
  public
    tag: String;
    attrs: Variant;
    children: array of TXml;
    text: String;
  end;
  TXmlArray = array of TXml;

// Parse to the root element: { tag, attrs: {}, children: [], text } (text: its own text, trimmed), or null.
function parseXml(src: String): TXml;
// the first child element with this tag (e may be nil)
function child(e: TXml; const tag: String): TXml;
// every child element with this tag
function childrenOf(e: TXml; const tag: String): TXmlArray;
// the element at a slash path below e ("metrics/wingspan")
function at(e: TXml; const path: String): TXml;
// an attribute's value, or undefined
function attr(e: TXml; const k: String): Variant;
function hasAttr(e: TXml; const k: String): Boolean;
function xmlUnescape(s: String): String;
// JS parseFloat(v) (NaN when it is not a number)
function JParseFloat(v: Variant): Variant;

implementation

function JParseFloat(v: Variant): Variant;
begin
  asm @result = parseFloat(@v); end;
end;

function xmlUnescape(s: String): String;
begin
  asm
    {
    const ENT = { amp: '&', lt: '<', gt: '>', quot: '"', apos: String.fromCharCode(39) };
    // (the pattern built from a string: a bare hash sign would be read by the Pascal scanner)
    @result = (@s).replace(new RegExp('&(' + '#' + 'x[0-9a-f]+|' + '#' + '\\d+|\\w+);', 'gi'), (m, e) => {
      if (e[0] === '#') {
        const n = e[1] === 'x' || e[1] === 'X' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
        return Number.isFinite(n) && n > 0 && n < 1114112 ? String.fromCodePoint(n) : m;
      }
      return ENT[e] ?? m;
    });
    }
  end;
end;

function newEl(const tag: String): TXml;
begin
  asm @result = { tag: @tag, attrs: {}, children: [], text: '' }; end;
end;

function findTagEnd(const s: String; i: Integer): Integer;
begin
  asm
    {
    let q = null;
    @result = -1;
    for (let k = @i; k < (@s).length; k++) {
      const c = (@s)[k];
      if (q) {
        if (c === q) q = null;
      } else if (c === '"' || c === String.fromCharCode(39)) q = c;
      else if (c === '>') { @result = k; break; }
    }
    }
  end;
end;

// the tag name at the start of a tag's body, or ''
function tagName(const body: String): String;
begin
  asm { const m = /^([^\s/>]+)/.exec(@body); @result = m ? m[1] : ''; } end;
end;

// the attributes of a tag's body (after its name), unescaped
procedure readAttrs(el: TXml; const rest: String);
begin
  var a := el.attrs;
  asm
    {
    const re = new RegExp('([^\\s=/]+)\\s*=\\s*("([^"]*)"|' +String.fromCharCode(39) + '([^' + String.fromCharCode(39) + ']*)' + String.fromCharCode(39) + ')', 'g');
    let m;
    while ((m = re.exec(@rest))) (@a)[m[1]] = m[3] ?? m[4] ?? '';
    }
  end;
  // (unescaped in Pascal order: every value)
  var keys: Variant;
  asm @keys = Object.keys(@a); end;
  for var i := 0 to ArrLen(keys) - 1 do a[keys[i]] := xmlUnescape(JStr(a[keys[i]]));
end;

procedure trimAll(e: TXml);
begin
  e.text := Variant(e.text).trim();
  for var c in e.children do trimAll(c);
end;

function parseXml(src: String): TXml;
var
  stack: TXmlArray;
  text: String;

  procedure flush;
  begin
    if text <> '' then
    begin
      var top := stack[stack.Length - 1];
      top.text := top.text + xmlUnescape(text);
      text := '';
    end;
  end;

begin
  var s: Variant := src;
  var root := newEl('#doc');
  stack := [root];
  var i := 0;
  var n := Integer(s.length);
  text := '';
  while i < n do
  begin
    var lt := Integer(s.indexOf('<', i));
    if lt < 0 then
    begin
      text := text + JStr(s.slice(i));
      break;
    end;
    text := text + JStr(s.slice(i, lt));
    if Truthy(s.startsWith('<!--', lt)) then
    begin
      var e := Integer(s.indexOf('-->', lt + 4));
      if e < 0 then i := n else i := e + 3;
      continue;
    end;
    if Truthy(s.startsWith('<![CDATA[', lt)) then
    begin
      var e := Integer(s.indexOf(']]>', lt + 9));
      var stop := e;
      if e < 0 then stop := n;
      var cd: String := JStr(s.slice(lt + 9, stop));
      asm @cd = (@cd).replace(/&/g, '&amp;'); end;
      text := text + cd;
      if e < 0 then i := n else i := e + 3;
      continue;
    end;
    var c1 := JStr(s[lt + 1]);
    if (c1 = '?') or (c1 = '!') then
    begin
      var e := Integer(s.indexOf('>', lt + 2));
      if e < 0 then i := n else i := e + 1;
      continue;
    end;
    var gt := findTagEnd(src, lt + 1);
    if gt < 0 then break;
    var body: Variant := s.slice(lt + 1, gt);
    i := gt + 1;
    flush;
    if JStr(body[0]) = '/' then
    begin
      // a closing tag: pop to its element (tolerating ones left open)
      var name := JStr(body.slice(1).trim());
      for var k := stack.Length - 1 downto 1 do
        if stack[k].tag = name then
        begin
          stack.SetLength(k);
          break;
        end;
      continue;
    end;
    var isSelf := Truthy(body.endsWith('/'));
    var nm := tagName(JStr(body));
    if nm = '' then continue;
    var el := newEl(nm);
    readAttrs(el, JStr(body.slice(Variant(nm).length)));
    stack[stack.Length - 1].children.Add(el);
    if not isSelf then stack.Add(el);
  end;
  flush;
  trimAll(root);
  if root.children.Length > 0 then result := root.children[0] else result := nil;
end;

function child(e: TXml; const tag: String): TXml;
begin
  result := nil;
  if not Assigned(e) then exit;
  for var c in e.children do if c.tag = tag then exit(c);
end;

function childrenOf(e: TXml; const tag: String): TXmlArray;
begin
  result := [];
  if not Assigned(e) then exit;
  for var c in e.children do if c.tag = tag then result.Add(c);
end;

function at(e: TXml; const path: String): TXml;
begin
  var parts := Variant(path).split('/');
  for var i := 0 to ArrLen(parts) - 1 do
  begin
    e := child(e, JStr(parts[i]));
    if not Assigned(e) then exit(nil);
  end;
  result := e;
end;

function attr(e: TXml; const k: String): Variant;
begin
  if not Assigned(e) then exit(Undefined);
  result := e.attrs[k];
end;

function hasAttr(e: TXml; const k: String): Boolean;
begin
  result := Assigned(e) and not IsUndef(e.attrs[k]);
end;

end.
