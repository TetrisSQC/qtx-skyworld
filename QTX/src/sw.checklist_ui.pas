unit sw.checklist_ui;

// 1:1 port of NativeJS/src/checklist_ui.js
// The checklist panel in flight (checklist.rs checklist_page, as a panel):
// the list open with the next item to do lit, items the sim sees ticking
// themselves, the rest ticked by a click; the lists stepped through with the
// arrows or "next" when one is done. N opens and closes it.

interface

uses
  qtx.sysutils, sw.js, sw.plane, sw.checklist;

type
  TChecklistPanel = class
  public
    c: TChecklists;
    el: Variant;
    key: String;
    constructor Create; overload;
    constructor Create(parent: Variant); overload;
    function open: Boolean;
    procedure toggle; overload;
    procedure toggle(&on: Boolean); overload;
    // a new flight: the ticks start over
    procedure reset;
    // Redraw (when open and something changed): plane, the autopilot on, the type's lists.
    procedure update(p: TPlane; apOn: Boolean; lists: Variant);
  end;

implementation

function ckEsc(const s: String): String;
begin
  result := StrReplace(StrReplace(StrReplace(s, '&', '&amp;'), '<', '&lt;'), '>', '&gt;');
end;

constructor TChecklistPanel.Create;
begin
  Create(JDoc.body);
end;

constructor TChecklistPanel.Create(parent: Variant);
begin
  c := TChecklists.Create;
  el := JDoc.createElement('div');
  el.id := 'checklist';
  el.hidden := true;
  parent.appendChild(el);
  key := '';
  el.addEventListener('pointerdown', procedure (e: Variant) begin e.stopPropagation(); end);
  el.addEventListener('click', procedure (e: Variant)
    begin
      var b := e.target.closest('[data-k],[data-go],[data-reset]');
      if not Truthy(b) then exit;
      if not IsUndef(b.dataset.k) then c.toggle(c.list, Round(JNum(b.dataset.k)))
      else if not IsUndef(b.dataset.go) then c.list := Round(Min(Max(JNum(b.dataset.go), 0), ArrLen(c.lists) - 1))
      else if not IsUndef(b.dataset.reset) then c.reset(c.lists);
      key := '';
    end);
end;

function TChecklistPanel.open: Boolean;
begin
  result := not Truthy(el.hidden);
end;

procedure TChecklistPanel.toggle;
begin
  toggle(not open);
end;

procedure TChecklistPanel.toggle(&on: Boolean);
begin
  el.hidden := not &on;
  key := '';
end;

procedure TChecklistPanel.reset;
begin
  if Truthy(c.lists) then c.reset(c.lists);
  key := '';
end;

procedure TChecklistPanel.update(p: TPlane; apOn: Boolean; lists: Variant);
begin
  if not open then exit;
  c.sync(lists);
  if ArrLen(lists) = 0 then
  begin
    if key <> 'none' then el.innerHTML := '<div class="ck-head"><b>Checkliste</b></div><p class="ck-none">Für dieses Luftfahrzeug gibt es hier keine Checkliste.</p>';
    key := 'none';
    exit;
  end;
  var st := c.state(p, apOn);
  var l := c.list;
  var list := lists[l];
  var done := st[l];
  var nItems := ArrLen(list.items);
  var k1 := '';
  for var i := 0 to ArrLen(done) - 1 do
    if Truthy(done[i][0]) then k1 := k1 + '1' else k1 := k1 + '0';
  var k2 := '';
  for var j := 0 to ArrLen(st) - 1 do
  begin
    var cnt := 0;
    for var i := 0 to ArrLen(st[j]) - 1 do if Truthy(st[j][i][0]) then Inc(cnt);
    if j > 0 then k2 := k2 + ',';
    k2 := k2 + IntToStr(cnt);
  end;
  var nk := IntToStr(l) + '|' + k1 + '|' + k2;
  if nk = key then exit;
  key := nk;
  var n := 0;
  var next := -1;
  for var i := 0 to ArrLen(done) - 1 do
  begin
    if Truthy(done[i][0]) then Inc(n)
    else if next < 0 then next := i;
  end;
  var all := n = nItems;
  var rows := '';
  for var k := 0 to nItems - 1 do
  begin
    var what := JStr(list.items[k][0]);
    var state := JStr(list.items[k][1]);
    var cls := 'ck-item ';
    if Truthy(done[k][0]) then cls := cls + 'done';
    cls := cls + ' ';
    if k = next then cls := cls + 'next';
    cls := cls + ' ';
    if Truthy(done[k][1]) then cls := cls + 'auto';
    var title := 'Abhaken';
    if Truthy(done[k][1]) then title := 'Hakt sich im Cockpit selbst ab';
    rows := rows + '<button class="' + cls + '" data-k="' + IntToStr(k) + '" title="' + title + '"><span class="ck-box"></span><span class="ck-what">' + ckEsc(what) + '</span><span class="ck-dots"></span><span class="ck-state">' + ckEsc(state) + '</span></button>';
  end;
  var nLists := ArrLen(lists);
  var nextList := '';
  if l + 1 < nLists then
  begin
    var rd := '';
    if all then rd := ' ready';
    nextList := '<button class="ck-next' + rd + '" data-go="' + IntToStr(l + 1) + '">Weiter: ' + ckEsc(JStr(lists[l + 1].name)) + ' ›</button>';
  end;
  var dots := '';
  for var j := 0 to nLists - 1 do
  begin
    var cl := '';
    if j = l then cl := 'on';
    var every := true;
    for var i := 0 to ArrLen(st[j]) - 1 do if not Truthy(st[j][i][0]) then begin every := false; break; end;
    if every then cl := cl + ' all';
    dots := dots + '<button data-go="' + IntToStr(j) + '" class="' + cl + '" title="' + ckEsc(JStr(lists[j].name)) + '"></button>';
  end;
  var dis0 := ''; if l = 0 then dis0 := 'disabled';
  var dis1 := ''; if l + 1 >= nLists then dis1 := 'disabled';
  var allC := ''; if all then allC := ' all';
  var allB := ''; if all then allB := 'all';
  var width: Float := (100 * n) / nItems;
  el.innerHTML := #10'      <div class="ck-head"><button data-go="' + IntToStr(l - 1) + '" ' + dis0 + ' aria-label="Vorige Liste">‹</button>'#10
    + '        <b>' + ckEsc(JStr(list.name)) + '</b><span class="ck-n' + allC + '">' + IntToStr(n) + ' / ' + IntToStr(nItems) + '</span>'#10
    + '        <button data-go="' + IntToStr(l + 1) + '" ' + dis1 + ' aria-label="Nächste Liste">›</button></div>'#10
    + '      <div class="ck-bar"><i style="width:' + JStr(width) + '%" class="' + allB + '"></i></div>'#10
    + '      <div class="ck-items">' + rows + '</div>'#10
    + '      <div class="ck-foot"><button class="ck-link" data-reset>Zurücksetzen</button>' + nextList + '</div>'#10
    + '      <div class="ck-lists">' + dots + '</div>';
end;

end.
