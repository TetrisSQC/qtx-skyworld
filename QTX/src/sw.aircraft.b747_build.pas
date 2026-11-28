unit sw.aircraft.b747_build;

// 1:1 port of NativeJS/src/aircraft/b747_build.js
// The Boeing 747-400's model put together: src/aircraft/b747/mod.rs `build()`.
// The exterior (b747_model) and the flight deck (b747_deck, deck.rs) get their
// own occlusion bakes: the deck a much finer one, with the nose's skin
// shutting it in (the "skin (occluder)" piece, baked with it and then dropped)
// and the light coming through the windows.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.airframe, sw.aircraft.b747_model, sw.aircraft.b747_deck;

type
  TB747Opts = record
    noAo: Boolean;              // JS opts.ao === false
    aoFull: Boolean;            // JS opts.aoQuality === 'full'
    noDeck: Boolean;            // JS opts.deck === false
    progress: TAoProgressFn;    // JS opts.progress(f)
  end;

// Build the 747 model.
function buildB747: TModel; overload;
function buildB747(const opts: TB747Opts): TModel; overload;

implementation

// The exterior's share of the bake time ('fast', measured).
function EXT_SHARE: Float; begin result := 0.15; end;

procedure smoothWalls(m: TMesh; const planes: TFloatArray);
begin
  var R := 0.25;
  var idx: TIntArray := [];
  for var i := 0 to m.count - 1 do
  begin
    if Abs(m.nrm[i * 3 + 2]) < 0.999 then continue;
    var z := m.pos[i * 3 + 2];
    var hit := false;
    for var zp in planes do if Abs(z - zp) < 0.002 then hit := true;
    if hit then idx.Add(i);
  end;
  if idx.Length = 0 then exit;
  var cell := NewMap;
  for var i in idx do
  begin
    var k := IntToStr(Floor(m.pos[i * 3] / R)) + ',' + IntToStr(Floor(m.pos[i * 3 + 1] / R)) + ',' + IntToStr(Floor(m.pos[i * 3 + 2] / R));
    if not Truthy(cell.has(k)) then cell.set(k, NewArr);
    cell.get(k).push(i);
  end;
  var outI: TIntArray := [];
  var outA: TFloatArray := [];
  for var i in idx do
  begin
    var x := m.pos[i * 3]; var y := m.pos[i * 3 + 1]; var z := m.pos[i * 3 + 2]; var nz := m.nrm[i * 3 + 2];
    var cx := Floor(x / R); var cy := Floor(y / R); var cz := Floor(z / R);
    var sum: Float := 0; var wsum: Float := 0;
    for var a := -1 to 1 do
      for var b := -1 to 1 do
        for var c := -1 to 1 do
        begin
          var list := cell.get(IntToStr(cx + a) + ',' + IntToStr(cy + b) + ',' + IntToStr(cz + c));
          if not Truthy(list) then continue;
          for var j in TIntArray(list) do
          begin
            if m.nrm[j * 3 + 2] * nz < 0.99 then continue;
            var d := Hypot3(m.pos[j * 3] - x, m.pos[j * 3 + 1] - y, m.pos[j * 3 + 2] - z);
            if d > R then continue;
            var w := 1 - d / R;
            sum := sum + m.col[j * 4 + 3] * w;
            wsum := wsum + w;
          end;
        end;
    outI.Add(i);
    if wsum > 0 then outA.Add(sum / wsum) else outA.Add(m.col[i * 4 + 3]);
  end;
  for var k := 0 to outI.Length - 1 do m.col[outI[k] * 4 + 3] := outA[k];
end;

// The bulkheads fore and aft are big flat walls: the per-vertex bake's noise
// (16 rays) shows on them as blotches, so their occlusion is averaged over
// 25 cm (vertices on the two bulkheads' planes, facing straight fore or aft).
procedure smoothBulkheads(const pieces: TPieceArray);
begin
  var planes: TFloatArray := [bz(D_FRONT), bz(D_BACK)];
  for var p in pieces do
    if (p.name = 'flight deck lining') or (p.name = 'flight deck furnishings') then smoothWalls(p.mesh, planes);
end;

function buildB747: TModel;
begin
  var o: TB747Opts;
  result := buildB747(o);
end;

function buildB747(const opts: TB747Opts): TModel;
begin
  var ao := not opts.noAo;
  var full := opts.aoFull;
  var b := TBuilder.Create;
  fuselage(b, wipers);
  flightDeck(b);
  sw.aircraft.b747_model.wings(b);
  engines(b);
  sw.aircraft.b747_model.tail(b);
  sw.aircraft.b747_model.gear(b);
  var tell := opts.progress;
  if ao then
  begin
    if Assigned(tell) then
      bakeExteriorAo(b.pieces, full, procedure (f: Float) begin tell(f * EXT_SHARE); end)
    else
      bakeExteriorAo(b.pieces, full, nil);
  end;
  if not opts.noDeck then
  begin
    // The flight deck gets its own, much finer bake: the nose's skin shuts
    // it in, the light comes through the windows.
    var d := TBuilder.Create;
    buildDeck(d);
    var nDeck := d.pieces.Length;
    var k := -1;
    for var i := 0 to b.pieces.Length - 1 do
      if b.pieces[i].name = 'flight deck section' then begin k := i; break; end;
    if k >= 0 then
    begin
      var skin := b.pieces[k].mesh.clone;
      var idx: TIntArray := [];
      var zMax := bz(9.5);
      var t := 0;
      while t < skin.idx.Length do
      begin
        var a := skin.idx[t]; var bb := skin.idx[t + 1]; var c := skin.idx[t + 2];
        if (skin.pos[a * 3 + 2] < zMax) and (skin.pos[bb * 3 + 2] < zMax) and (skin.pos[c * 3 + 2] < zMax) then
        begin
          idx.Add(a); idx.Add(bb); idx.Add(c);
        end;
        t := t + 3;
      end;
      skin.idx := idx;
      d.fixed('skin (occluder)', G_ENGINE, skin);
    end;
    if ao then
    begin
      var cfg: TAoCfg;
      if full then cfg.vox := 0.02 else cfg.vox := 0.035;
      cfg.reach := 4.5;
      if full then cfg.rays := 48 else cfg.rays := 16;
      if Assigned(tell) then
        cfg.progress := procedure (f: Float) begin tell(EXT_SHARE + f * (1 - EXT_SHARE)); end;
      cfg.open := function (const q: TVec; p: Float): Boolean
        begin
          if p = pat.LINING then result := liningWindow(q) < 0 else result := window(q) < 0;
        end;
      bakeAo(d.pieces, cfg);
      smoothBulkheads(d.pieces);
    end;
    var off := b.pieces.Length;
    for var i := 0 to nDeck - 1 do
    begin
      var p := d.pieces[i];
      if p.parent >= 0 then p.parent := p.parent + off;
      b.pieces.Add(p);
    end;
  end;
  // The doors on the gear legs are baked tucked against the strut, but
  // spend most of their time flush with the belly in the open air.
  for var p in b.pieces do
  begin
    if not Variant(p.name).endsWith('gear leg') then continue;
    var m := p.mesh;
    for var i := 0 to m.count - 1 do
      if m.mat[i * 4] = mat.LIVERY then m.col[i * 4 + 3] := 0.9;
  end;
  result := TModel.finish(b.pieces);
end;

end.
