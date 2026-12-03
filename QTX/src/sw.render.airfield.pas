unit sw.render.airfield;

// 1:1 port of NativeJS/src/render/airfield.js
// Airfields round the camera (port of the Rust airfield pass, airfield.wgsl
// and lights.wgsl): the terrain workers build each one (sw.airfield.field)
// and level the ground under it (sw.airfield.level); this layer asks for the
// ones near the camera and draws their pavement and paint (blended over the
// terrain), the fixed objects (sw.airfield.models: PAPI units, windsock
// poles, floodlight masts, the aircraft on the stands) and the lights
// (edge, threshold, approach, PAPI, taxiway, beacon) as glowing sprites.
// The shaders are sw.render.airfield_wgsl (generated).
// The per-field records stay JS objects ({state, ident, center, vbuf, ...});
// a field's TTraffic is kept in it as `traffic`.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.webgpu, sw.render.renderer, sw.render.airfield_wgsl,
  sw.airfield.field, sw.airfield.models, sw.airfield.traffic, sw.airfield.geo, sw.terrain.world, sw.live,
  sw.wake, sw.turbines;

type
  // the ground services' vehicles for this frame (sw.ground draw): fills out, or returns null
  TGroundFillFn = function(const cam: TVec; outp: Variant): Variant;

  TAirfieldLayer = class(TRenderLayer)
  public
    r: TRenderer;
    world: TWorld;
    enabled: Boolean;
    // parts (the performance test switches them one by one)
    showPave, showProps, showLights, showTraffic: Boolean;
    // ident -> {state, gpu, center, ...}
    fields: Variant;
    pending: Integer;
    lastAsk: Float;
    // JS askAt null: []
    askAt: TVec;
    stats: Variant;
    // what moves the traffic this frame (setTraffic): {dt, player, windFrom, windKt}
    tctx: Variant;
    // the real traffic (main sets it while it is on; nil: off). JS `live`
    live: TLiveTraffic;
    // JS this.draw: the fields drawn this frame
    drawList: Variant;
    ownDraw: Integer;
    uLayout, pPave, pProps, pPropsShadow, pLights: Variant;
    own, liveF: Variant;
    models, mVerts, mIdx: Variant;
    _baseModels, _extra: Variant;
    // more instances drawn round the camera like the live traffic: the wind
    // turbines (sw.turbines) and the ground services' vehicles (sw.ground)
    turbF, groundF, sets: Variant;
    // {turbines (a TTurbines, boxed), base mesh id, wind {dir, speed}, time, night}, set by main each frame; or null
    turb: Variant;
    // (cam, out) -> out filled with the ground vehicles (sw.ground draw), or null; set by main
    groundFill: TGroundFillFn;
    constructor Create(renderer: TRenderer; aworld: TWorld);
    procedure init;
    procedure _packUp(amodels: Variant);
    // The nearest gate a jet bridge can swing from to a door (planet frame), on its left (unit) ahead of the wing: planet frame, or null.
    function gateNear(const door, left: TVec): Variant;
    // More instanced models after the airfield's own ({pos, nrm, col, idx} each): returns the first one's mesh id.
    function addModels(amodels: Variant): Integer;
    // The airport traffic in the air near pos, as wake sources: [{id, pos, vel, span, mass}].
    function wakeSources(const pos: TVec; reach: Float; outp: Variant): Variant;
    // which airfields (promises)
    function look(lat, lon: Float): Variant;
    function build(a: Variant): Variant;
    procedure upload(f, data: Variant);
    // Grow a field's dynamic buffer to hold `bytes`.
    function dynBuf(old: Variant; bytes: Integer): Variant;
    // Move a field's traffic on and write its instances and lights. cam: the camera (planet frame).
    procedure stepTraffic(fl: Variant; const cam: TVec; time: Float);
    // Upload moving instances and lights (out = {byMesh, lights}) into fl.tProps/tRuns/tLights.
    procedure uploadMoving(fl, &out: Variant);
    // What moves the airport traffic this frame (main): dt (s of game time,
    // 0 while paused), the flown aircraft's position (planet frame) or null,
    // the wind (from, deg; kt).
    procedure setTraffic(dt: Float; player: Variant; windFrom, windKt: Float);
    procedure release(f: Variant);
    // The aircraft's lights for this frame (main ownLights): centre = its
    // position (planet frame), lights = [{at: [x, y, z] from the centre (m),
    // inten, col: [r, g, b] 0..1, dir: [x, y, z] or zero, spread}].
    procedure setOwnLights(center, lights: Variant);
    procedure prepare(f: Variant); override;
    procedure drawOpaque(pass, f: Variant); override;
    procedure drawShadow(pass: Variant; c: Integer; f: Variant); override;
    procedure drawTransparent(pass, f: Variant); override;
  end;

implementation

const
  // How near (m, past its reach) an airfield is built, and how far it is kept.
  BUILD_AT = 9000;
  DROP_AT = 18000;
  MAX_FIELDS = 4;

// sw.geo R (inside TAirfieldLayer the field r hides it)
function EARTH_R: Float; begin result := R; end;

function asTraffic(v: Variant): TTraffic;
begin
  asm @result = @v; end;
end;

function boxTraffic(t: TTraffic): Variant;
begin
  asm @result = @t; end;
end;

function uniformEntry: Variant;
begin
  result := O(['binding', 0, 'visibility', SS_VERTEX or SS_FRAGMENT, 'buffer', O(['type', 'uniform'])]);
end;

function attr(loc, offset: Integer; const fmt: String): Variant;
begin
  result := O(['shaderLocation', loc, 'offset', offset, 'format', fmt]);
end;

// (2 tan(fov/2)) / screen height: one pixel's angle
function pixelOf(r: TRenderer; f: Variant): Float;
begin
  var fov: Float := JNum(Coalesce(f.fovY, 1));
  result := (2 * Tan(fov / 2)) / Max(r.size[1], 1);
end;

// east at the camera
function eastOf(const cam: TVec): TVec;
begin
  var rr := Hypot3(cam[0], cam[1], cam[2]);
  var up: TVec := [cam[0] / rr, cam[1] / rr, cam[2] / rr];
  var hl := Hypot2(up[0], up[1]);
  if hl > 1e-6 then result := [-up[1] / hl, up[0] / hl, 0] else result := [1.0, 0.0, 0.0];
end;

function trafficSeed(idx: Variant): Integer;
begin
  asm @result = Math.imul((@idx) | 0, 2654435761) ^ 0x5bd1e995; end;
end;

function newSet(d, layout: Variant): Variant;
begin
  result := O(['ubuf', d.createBuffer(BufferDesc(48, BU_UNIFORM or BU_COPY_DST)), 'tout', O(['byMesh', NewMap, 'lights', NewArr]), 'tRuns', NewArr, 'tNLights', 0]);
  result.group := d.createBindGroup(O(['layout', layout, 'entries', Arr([BindBuffer(0, result.ubuf)])]));
end;

constructor TAirfieldLayer.Create(renderer: TRenderer; aworld: TWorld);
begin
  r := renderer;
  world := aworld;
  &label := 'Flugplätze';
  hasPrepare := true;
  hasDrawOpaque := true;
  hasDrawShadow := true;
  hasDrawTransparent := true;
  enabled := true;
  showPave := true;
  showProps := true;
  showLights := true;
  fields := NewMap;
  pending := 0;
  lastAsk := -1e9;
  askAt := [];
  stats := O(['fields', 0, 'lights', 0, 'props', 0, 'moving', 0]);
  showTraffic := true;
  tctx := O(['dt', 0, 'player', JNull, 'windFrom', 0, 'windKt', 0]);
  live := nil;
  drawList := NewArr;
  ownDraw := 0;
  init;
end;

procedure TAirfieldLayer.init;
begin
  var d := r.device;
  uLayout := d.createBindGroupLayout(O(['entries', Arr([uniformEntry])]));
  var layout := d.createPipelineLayout(O(['bindGroupLayouts', Arr([r.globalsLayout, uLayout])]));
  var ms := O(['count', MSAA]);
  var blendOver := O(['color', O(['srcFactor', 'one', 'dstFactor', 'one-minus-src-alpha', 'operation', 'add']), 'alpha', O(['srcFactor', 'one', 'dstFactor', 'one-minus-src-alpha', 'operation', 'add'])]);
  var blendAdd := O(['color', O(['srcFactor', 'one', 'dstFactor', 'one', 'operation', 'add']), 'alpha', O(['srcFactor', 'zero', 'dstFactor', 'one', 'operation', 'add'])]);
  var pm := d.createShaderModule(ShaderDesc(PAVEMENT_WGSL, 'airfield pavement'));
  pPave := d.createRenderPipeline(O([
    'label', 'airfield pavement',
    'layout', layout,
    'vertex', O([
      'module', pm,
      'entryPoint', 'vs',
      'buffers', Arr([O([
        'arrayStride', AV * 4,
        'attributes', Arr([attr(0, 0, 'float32x3'), attr(1, 12, 'float32x4'), attr(2, 28, 'float32x4'), attr(3, 44, 'float32'), attr(4, 48, 'float32x2')])])])]),
    'fragment', O(['module', pm, 'entryPoint', 'fs', 'targets', Arr([O(['format', HDR, 'blend', blendOver]), O(['format', MAIN_TARGETS[1].format, 'writeMask', 0])])]),
    'primitive', O(['topology', 'triangle-list', 'cullMode', 'none']),
    'depthStencil', O(['format', DEPTH, 'depthWriteEnabled', false, 'depthCompare', 'greater']),
    'multisample', ms]));
  var om := d.createShaderModule(ShaderDesc(PROPS_WGSL, 'airfield props'));
  var propsVertex := O([
    'module', om,
    'entryPoint', 'vs',
    'buffers', Arr([
      O(['arrayStride', 40, 'attributes', Arr([attr(0, 0, 'float32x3'), attr(1, 12, 'float32x3'), attr(2, 24, 'float32x4')])]),
      O([
        'arrayStride', PV * 4,
        'stepMode', 'instance',
        'attributes', Arr([attr(3, 0, 'float32x4'), attr(4, 16, 'float32x4'), attr(5, 32, 'float32x4'), attr(6, 48, 'float32x4')])])])]);
  pProps := d.createRenderPipeline(O([
    'label', 'airfield props',
    'layout', layout,
    'vertex', propsVertex,
    'fragment', O(['module', om, 'entryPoint', 'fs', 'targets', MAIN_TARGETS]),
    'primitive', O(['topology', 'triangle-list', 'cullMode', 'none']),
    'depthStencil', O(['format', DEPTH, 'depthWriteEnabled', true, 'depthCompare', 'greater']),
    'multisample', ms]));
  // (the props, parked and moving aircraft into the sun's shadow map)
  pPropsShadow := r.shadowPipeline('airfield props', layout, propsVertex);
  var lm := d.createShaderModule(ShaderDesc(LIGHTS_WGSL, 'airfield lights'));
  pLights := d.createRenderPipeline(O([
    'label', 'airfield lights',
    'layout', layout,
    'vertex', O([
      'module', lm,
      'entryPoint', 'vs',
      'buffers', Arr([O([
        'arrayStride', LV * 4,
        'stepMode', 'instance',
        'attributes', Arr([attr(0, 0, 'float32x4'), attr(1, 16, 'float32x4'), attr(2, 32, 'float32x4'), attr(3, 48, 'float32x4')])])])]),
    'fragment', O(['module', lm, 'entryPoint', 'fs', 'targets', Arr([O(['format', HDR, 'blend', blendAdd]), O(['format', MAIN_TARGETS[1].format, 'writeMask', 0])])]),
    'primitive', O(['topology', 'triangle-list', 'cullMode', 'none']),
    'depthStencil', O(['format', DEPTH, 'depthWriteEnabled', false, 'depthCompare', 'greater']),
    'multisample', ms]));
  // the flown aircraft's own lights (nav, tail, strobes, beacon, landing):
  // sprites like the airfield's, round the aircraft, rewritten each frame
  own := O(['n', 0, 'center', Arr([0, 0, 0]), 'data', F32(LV * 16)]);
  // real air traffic (sw.live), drawn round the camera like a field at it
  liveF := O(['ubuf', d.createBuffer(BufferDesc(48, BU_UNIFORM or BU_COPY_DST)), 'tout', O(['byMesh', NewMap, 'lights', NewArr]), 'tRuns', NewArr, 'tNLights', 0]);
  liveF.group := d.createBindGroup(O(['layout', uLayout, 'entries', Arr([BindBuffer(0, liveF.ubuf)])]));
  own.ubuf := d.createBuffer(BufferDesc(48, BU_UNIFORM or BU_COPY_DST));
  own.group := d.createBindGroup(O(['layout', uLayout, 'entries', Arr([BindBuffer(0, own.ubuf)])]));
  own.lbuf := d.createBuffer(BufferDesc(Integer(own.data.byteLength), BU_VERTEX or BU_COPY_DST));
  mVerts := JNull;
  mIdx := JNull;
  _extra := JNull;
  _baseModels := buildModels;
  _packUp(_baseModels);
  // more instances drawn round the camera like the live traffic: the wind
  // turbines (sw.turbines) and the ground services' vehicles (sw.ground)
  turbF := newSet(d, uLayout);
  groundF := newSet(d, uLayout);
  sets := Arr([turbF, groundF]);
  turb := JNull;
  groundFill := nil;
end;

procedure TAirfieldLayer._packUp(amodels: Variant);
begin
  var d := r.device;
  var pk := packModels(amodels);
  models := pk.draws;
  if Truthy(mVerts) then mVerts.destroy();
  if Truthy(mIdx) then mIdx.destroy();
  mVerts := d.createBuffer(BufferDesc(Integer(pk.verts.byteLength), BU_VERTEX or BU_COPY_DST));
  d.queue.writeBuffer(mVerts, 0, pk.verts);
  mIdx := d.createBuffer(BufferDesc(Integer(pk.idx.byteLength), BU_INDEX or BU_COPY_DST));
  d.queue.writeBuffer(mIdx, 0, pk.idx);
end;

function TAirfieldLayer.gateNear(const door, left: TVec): Variant;
begin
  var best: Variant := JNull;
  var bd := Inf;
  var vals: Variant;
  asm @vals = [...(@Self).fields.values()]; end;
  for var i := 0 to ArrLen(vals) - 1 do
  begin
    var g := vals[i].geo;
    if (not Truthy(g)) or (not Truthy(g.gates)) or (ArrLen(g.gates) = 0) then continue;
    var dl := gLocal(g, door);
    var ll := gLocal(g, [door[0] + left[0] * 10, door[1] + left[1] * 10, door[2] + left[2] * 10]);
    var lv: TVec := [ll[0] - dl[0], ll[1] - dl[1]];
    for var k := 0 to ArrLen(g.gates) - 1 do
    begin
      var gp := TVec(g.gates[k][0]);
      var run := Hypot2(dl[0] - gp[0], dl[1] - gp[1]);
      if (run < 9) or (run >= 75) or ((gp[0] - dl[0]) * lv[0] + (gp[1] - dl[1]) * lv[1] <= 0) then continue;
      if run < bd then
      begin
        bd := run;
        var wv := gWorld(g, gp, gH(g, gp));
        best := Arr([wv[0], wv[1], wv[2]]);
      end;
    end;
  end;
  result := best;
end;

function TAirfieldLayer.addModels(amodels: Variant): Integer;
begin
  var n := 0;
  if Truthy(_extra) then n := ArrLen(_extra);
  result := ArrLen(_baseModels) + n;
  if Truthy(_extra) then _extra := _extra.concat(amodels) else _extra := NewArr.concat(amodels);
  _packUp(_baseModels.concat(_extra));
end;

function TAirfieldLayer.wakeSources(const pos: TVec; reach: Float; outp: Variant): Variant;
begin
  if not Truthy(outp) then outp := NewArr;
  var ents: Variant;
  asm @ents = [...(@Self).fields.entries()]; end;
  var types := TYPES;
  var masses := TYPE_MASS;
  for var i := 0 to ArrLen(ents) - 1 do
  begin
    var ident := JStr(ents[i][0]);
    var fl := ents[i][1];
    if (not Truthy(fl.traffic)) or (not Truthy(fl.geo)) then continue;
    var g := fl.geo;
    var hsh: Integer;
    asm
      {
        let h = 2166136261;
        const s = @ident;
        for (let k = 0; k < s.length; k++) h = Math.imul(h ^ s.charCodeAt(k), 16777619) >>> 0;
        @hsh = h;
      }
    end;
    var mv := asTraffic(fl.traffic).movers;
    for var k := 0 to ArrLen(mv) - 1 do
    begin
      var m := mv[k];
      if (not (Float(m.alt) > 0)) or (Float(m.v) < 20) then continue;
      var ty := types[m.ty];
      var p := gWorld(g, TVec(m.pos), Float(m.refH) + Float(m.alt) + Float(ty.cy));
      if Hypot3(p[0] - pos[0], p[1] - pos[1], p[2] - pos[2]) > reach then continue;
      var sp := Sin((Float(m.pitch) * PI) / 180);
      var cp := Cos((Float(m.pitch) * PI) / 180);
      var v: Float := m.v;
      var vel := gDir3(g, [Float(m.hdg[0]) * cp * v, Float(m.hdg[1]) * cp * v, sp * v]);
      outp.push(O(['id', IntToStr(hsh) + ':' + JStr(m.id), 'pos', Arr([p[0], p[1], p[2]]), 'vel', Arr([vel[0], vel[1], vel[2]]), 'span', ty.span, 'mass', masses[Integer(m.ty)]]));
    end;
  end;
  result := outp;
end;

// ---------------------------------------------------------------- which airfields
function TAirfieldLayer.look(lat, lon: Float): Variant;
begin
  var me := Self;
  result := world.ask(O(['type', 'fieldsNear', 'lat', lat, 'lon', lon, 'radius', 25000])).then(function (res: Variant): Variant
    begin
      var list := Coalesce(res.list, NewArr);
      if not Truthy(list) then list := NewArr;
      for var i := 0 to ArrLen(list) - 1 do
      begin
        var a := list[i];
        if (not Truthy(a.paved)) or Truthy(me.fields.has(a.ident)) or (me.pending >= 1) then continue;
        if JNum(a.d) > JNum(a.reach) + BUILD_AT then continue;
        if JNum(me.fields.size) >= MAX_FIELDS then break;
        me.build(a);
      end;
      result := JNull;
    end);
end;

function TAirfieldLayer.build(a: Variant): Variant;
begin
  var me := Self;
  pending := pending + 1;
  fields.set(a.ident, O(['state', 'loading', 'ident', a.ident]));
  result := world.ask(O(['type', 'field', 'idx', a.idx])).then(function (res: Variant): Variant
    begin
      me.pending := me.pending - 1;
      result := JNull;
      var f := me.fields.get(a.ident);
      if not Truthy(f) then exit;
      if not Truthy(res.ok) then
      begin
        var aid := a.ident; var aerr := res.error;
        asm console.warn('airfield', @aid, @aerr); end;
        f.state := 'failed';
        exit;
      end;
      me.upload(f, res.field);
      if Truthy(res.field.patch) then me.world.addPatch(res.field.patch);
    end);
end;

procedure TAirfieldLayer.upload(f, data: Variant);
begin
  var d := r.device;
  var buf := function (arr: Variant; usage: Integer): Variant
    begin
      if ArrLen(arr) = 0 then exit(JNull);
      var b := d.createBuffer(BufferDesc(Max(Integer(arr.byteLength), 16), usage or BU_COPY_DST));
      d.queue.writeBuffer(b, 0, arr);
      result := b;
    end;
  f.center := data.center;
  f.radius := data.radius;
  f.name := data.name;
  f.runways := data.runways;
  f.vbuf := buf(data.verts, BU_VERTEX);
  f.ibuf := buf(data.idx, BU_INDEX);
  f.nIdx := ArrLen(data.idx);
  f.lbuf := buf(data.lights, BU_VERTEX);
  f.nLights := ArrLen(data.lights) / LV;
  // props sorted by model, one run each
  var props := data.props;
  var n := ArrLen(props) div PV;
  var order := NewArr;
  for var i := 0 to n - 1 do order.push(i);
  order.sort(lambda (x, y: Variant): Float => JNum(props[Integer(x) * PV + 3]) - JNum(props[Integer(y) * PV + 3]));
  var sorted := F32(ArrLen(props));
  for var i := 0 to n - 1 do
  begin
    var k := Integer(order[i]);
    sorted.set(props.subarray(k * PV, k * PV + PV), i * PV);
  end;
  f.runs := NewArr;
  var i := 0;
  while i < n do
  begin
    var mesh := JNum(sorted[i * PV + 3]);
    var j := i;
    while (j < n) and (JNum(sorted[j * PV + 3]) = mesh) do j := j + 1;
    f.runs.push(O(['mesh', mesh, 'first', i, 'n', j - i]));
    i := j;
  end;
  f.pbuf := buf(sorted, BU_VERTEX);
  f.ubuf := d.createBuffer(BufferDesc(48, BU_UNIFORM or BU_COPY_DST));
  f.group := d.createBindGroup(O(['layout', uLayout, 'entries', Arr([BindBuffer(0, f.ubuf)])]));
  f.state := 'ready';
  f.nProps := n;
  // the moving part: aircraft at the stands and on the move, ground crews, windsocks
  if Truthy(data.socks) then f.socks := data.socks else f.socks := NewArr;
  if Truthy(data.geo) then
  begin
    f.geo := data.geo;
    f.traffic := boxTraffic(TTraffic.Create(f.geo, trafficSeed(data.idx)));
    f.tout := O(['byMesh', NewMap, 'lights', NewArr]);
    f.tProps := JNull;
    f.tLights := JNull;
    f.tRuns := NewArr;
    f.tNLights := 0;
  end;
end;

function TAirfieldLayer.dynBuf(old: Variant; bytes: Integer): Variant;
begin
  if Truthy(old) and (JNum(old.size) >= bytes) then exit(old);
  if Truthy(old) then old.destroy();
  result := r.device.createBuffer(BufferDesc(Max(1024, Round(Pow(2, Ceil(Log2F(bytes))))), BU_VERTEX or BU_COPY_DST));
end;

procedure TAirfieldLayer.stepTraffic(fl: Variant; const cam: TVec; time: Float);
begin
  var g := fl.geo; var c := tctx;
  var player: Variant := JNull;
  if Truthy(c.player) then
  begin
    var pp := TVec(c.player);
    var lp := gLocal(g, pp);
    player := Arr([lp, Hypot3(pp[0], pp[1], pp[2]) - EARTH_R - gH(g, lp)]);
  end;
  var tr := asTraffic(fl.traffic);
  tr.step(g, Min(JNum(c.dt), 0.1), JNum(c.windFrom), JNum(c.windKt), 1, player);
  var gc := TVec(g.center);
  var camRel: TVec := [cam[0] - gc[0], cam[1] - gc[1], cam[2] - gc[2]];
  var &out := tr.draw(g, camRel, fl.tout);
  windsocks(g, fl.socks, JNum(c.windFrom), JNum(c.windKt), time, procedure (mesh: Integer; const o, x, y, z, t: TVec)
    begin
      var l := &out.byMesh.get(mesh);
      if not Truthy(l) then
      begin
        l := NewArr;
        &out.byMesh.set(mesh, l);
      end;
      l.push(o[0], o[1], o[2], mesh, x[0], x[1], x[2], t[0], y[0], y[1], y[2], t[1], z[0], z[1], z[2], t[2]);
    end);
  uploadMoving(fl, &out);
end;

procedure TAirfieldLayer.uploadMoving(fl, &out: Variant);
begin
  var total := 0;
  var keys: Variant;
  asm @keys = [...(@out).byMesh.keys()].sort(function (x, y) { return x - y; }); end;
  for var i := 0 to ArrLen(keys) - 1 do total := total + ArrLen(&out.byMesh.get(keys[i]));
  var d := r.device;
  fl.tRuns := NewArr;
  if total > 0 then
  begin
    if (not Truthy(fl.tScratch)) or (ArrLen(fl.tScratch) < total) then fl.tScratch := F32(total * 1.5);
    var a := fl.tScratch;
    var k := 0;
    for var i := 0 to ArrLen(keys) - 1 do
    begin
      var mesh := keys[i];
      var l := &out.byMesh.get(mesh);
      if ArrLen(l) = 0 then continue;
      fl.tRuns.push(O(['mesh', mesh, 'first', k / PV, 'n', ArrLen(l) / PV]));
      a.set(l, k);
      k := k + ArrLen(l);
    end;
    fl.tProps := dynBuf(fl.tProps, total * 4);
    d.queue.writeBuffer(fl.tProps, 0, a, 0, total);
  end;
  fl.tNLights := ArrLen(&out.lights) / LV;
  if JNum(fl.tNLights) > 0 then
  begin
    var la := F32(&out.lights);
    fl.tLights := dynBuf(fl.tLights, Integer(la.byteLength));
    d.queue.writeBuffer(fl.tLights, 0, la);
  end;
end;

procedure TAirfieldLayer.setTraffic(dt: Float; player: Variant; windFrom, windKt: Float);
begin
  tctx := O(['dt', dt, 'player', player, 'windFrom', windFrom, 'windKt', windKt]);
end;

procedure TAirfieldLayer.release(f: Variant);
begin
  for var b in [f.vbuf, f.ibuf, f.lbuf, f.pbuf, f.ubuf, f.tProps, f.tLights] do
    if Truthy(b) then b.destroy();
  if JStr(f.state) = 'ready' then world.dropPatch(f.ident);
end;

// ---------------------------------------------------------------- per frame
procedure TAirfieldLayer.setOwnLights(center, lights: Variant);
begin
  var ow := own;
  ow.center := center;
  ow.n := Min(ArrLen(lights), 16);
  for var i := 0 to Integer(ow.n) - 1 do
  begin
    var l := lights[i];
    ow.data.set(Arr([l.at[0], l.at[1], l.at[2], l.inten, l.dir[0], l.dir[1], l.dir[2], l.spread, l.col[0], l.col[1], l.col[2], 0, 0, 0, 255, 1]), i * LV);
  end;
end;

procedure TAirfieldLayer.prepare(f: Variant);
begin
  drawList := NewArr;
  var cam := TVec(f.cam);
  begin
    // the own lights go with the aircraft, airfields on or off
    var ow := own;
    if Integer(ow.n) > 0 then
    begin
      var pixel := pixelOf(r, f);
      var east := eastOf(cam);
      var d := r.device;
      var oc := ow.center;
      d.queue.writeBuffer(ow.ubuf, 0, F32(Arr([JNum(oc[0]) - cam[0], JNum(oc[1]) - cam[1], JNum(oc[2]) - cam[2], 0, pixel, 0, 0.08, 0, east[0], east[1], east[2], 0])));
      d.queue.writeBuffer(ow.lbuf, 0, ow.data, 0, Integer(ow.n) * LV);
    end;
    ownDraw := Integer(ow.n);
  end;
  // the real traffic (main sets live to a TLiveTraffic while it is on)
  begin
    var L := liveF;
    L.tRuns := NewArr;
    L.tNLights := 0;
    if Assigned(live) and (ArrLen(live.planes) > 0) then
    begin
      var pixel := pixelOf(r, f);
      var east := eastOf(cam);
      r.device.queue.writeBuffer(L.ubuf, 0, F32(Arr([0, 0, 0, 0, pixel, 0, 0, 0, east[0], east[1], east[2], 0])));
      uploadMoving(L, live.draw(cam, L.tout));
    end;
  end;
  // the wind turbines and the ground services' vehicles
  for var si := 0 to 1 do
  begin
    var S := sets[si];
    S.tRuns := NewArr;
    S.tNLights := 0;
    var outS: Variant := JNull;
    if si = 0 then
    begin
      var t := turb;
      if Truthy(t) and Truthy(t.turbines) then
      begin
        var tb: TTurbines;
        asm @tb = (@t).turbines; end;
        if ArrLen(tb.nearList) > 0 then outS := tb.draw(cam, t.time, t.wind, Truthy(t.night), t.base, S.tout) else continue;
      end
      else continue;
    end
    else
    begin
      if not Assigned(groundFill) then continue;
      outS := groundFill(cam, S.tout);
    end;
    if not Truthy(outS) then continue;
    var pixel := pixelOf(r, f);
    var east := eastOf(cam);
    r.device.queue.writeBuffer(S.ubuf, 0, F32(Arr([0, 0, 0, 0, pixel, 0, 0, 0, east[0], east[1], east[2], 0])));
    uploadMoving(S, outS);
  end;
  if not enabled then exit;
  var lla := posToLla(cam);
  var lat := lla[0]; var lon := lla[1]; var alt := lla[2];
  var now := JNum(f.time);
  // look for airfields every few seconds, or after moving a couple of km
  var moved := Inf;
  if askAt.Length > 0 then moved := Hypot3(cam[0] - askAt[0], cam[1] - askAt[1], cam[2] - askAt[2]);
  if (alt < 15000) and ((now - lastAsk > 4) or (moved > 2500)) and (pending = 0) then
  begin
    lastAsk := now;
    askAt := cam.Copy(0, cam.Length);
    look((lat * 180) / PI, (lon * 180) / PI).catch(procedure (e: Variant) begin ConsoleWarn('airfields: ' + JStr(e.message)); end);
  end;
  var d := r.device;
  var pixel := pixelOf(r, f);
  var lights: Float := 0; var props: Float := 0; var moving := 0;
  var ents: Variant;
  asm @ents = [...(@Self).fields.entries()]; end;
  for var ei := 0 to ArrLen(ents) - 1 do
  begin
    var k := ents[ei][0]; var fl := ents[ei][1];
    if JStr(fl.state) <> 'ready' then continue;
    var fc := fl.center;
    var rel: TVec := [JNum(fc[0]) - cam[0], JNum(fc[1]) - cam[1], JNum(fc[2]) - cam[2]];
    var dist := Hypot3(rel[0], rel[1], rel[2]);
    if dist > JNum(fl.radius) + DROP_AT then
    begin
      release(fl);
      fields.delete(k);
      continue;
    end;
    var hc := Hypot3(cam[0], cam[1], cam[2]);
    var up: TVec := [cam[0] / hc, cam[1] / hc, cam[2] / hc];
    var east: TVec;
    if Hypot2(up[0], up[1]) > 1e-6 then east := [-up[1] / Hypot2(up[0], up[1]), up[0] / Hypot2(up[0], up[1]), 0] else east := [1.0, 0.0, 0.0];
    d.queue.writeBuffer(fl.ubuf, 0, F32(Arr([rel[0], rel[1], rel[2], 0, pixel, 0, 0, 0, east[0], east[1], east[2], 0])));
    drawList.push(fl);
    if Truthy(fl.traffic) and showTraffic and (dist < 40000) then
    begin
      stepTraffic(fl, cam, now);
      moving := moving + ArrLen(asTraffic(fl.traffic).movers);
    end
    else if Truthy(fl.traffic) then
    begin
      fl.tRuns := NewArr;
      fl.tNLights := 0;
    end;
    lights := lights + JNum(fl.nLights) + JNum(Coalesce(fl.tNLights, 0));
    props := props + JNum(fl.nProps);
  end;
  var names := NewArr;
  for var i := 0 to ArrLen(drawList) - 1 do names.push(drawList[i].ident);
  stats := O(['fields', ArrLen(drawList), 'lights', lights, 'props', props, 'moving', moving, 'names', names]);
end;

procedure drawRuns(pass, models, runs: Variant);
begin
  for var i := 0 to ArrLen(runs) - 1 do
  begin
    var run := runs[i];
    var m := models[run.mesh];
    if Truthy(m) and Truthy(m.count) then pass.drawIndexed(m.count, run.n, m.first, m.base, run.first);
  end;
end;

procedure TAirfieldLayer.drawOpaque(pass, f: Variant);
begin
  var all := Arr([liveF]).concat(sets);
  for var li := 0 to ArrLen(all) - 1 do
  begin
    var L := all[li];
    if ArrLen(L.tRuns) = 0 then continue;
    pass.setPipeline(pProps);
    pass.setVertexBuffer(0, mVerts);
    pass.setIndexBuffer(mIdx, 'uint32');
    pass.setBindGroup(1, L.group);
    pass.setVertexBuffer(1, L.tProps);
    drawRuns(pass, models, L.tRuns);
  end;
  if ArrLen(drawList) = 0 then exit;
  pass.setPipeline(pPave);
  for var i := 0 to ArrLen(drawList) - 1 do
  begin
    var fl := drawList[i];
    if (not Truthy(fl.ibuf)) or (not showPave) then continue;
    pass.setBindGroup(1, fl.group);
    pass.setVertexBuffer(0, fl.vbuf);
    pass.setIndexBuffer(fl.ibuf, 'uint32');
    pass.drawIndexed(fl.nIdx);
  end;
  pass.setPipeline(pProps);
  pass.setVertexBuffer(0, mVerts);
  pass.setIndexBuffer(mIdx, 'uint32');
  for var i := 0 to ArrLen(drawList) - 1 do
  begin
    var fl := drawList[i];
    if (not Truthy(fl.pbuf)) or (not showProps) then continue;
    pass.setBindGroup(1, fl.group);
    pass.setVertexBuffer(1, fl.pbuf);
    drawRuns(pass, models, fl.runs);
  end;
  // the traffic, ground crews and windsocks
  for var i := 0 to ArrLen(drawList) - 1 do
  begin
    var fl := drawList[i];
    if (ArrLen(fl.tRuns) = 0) or (not showProps) then continue;
    pass.setBindGroup(1, fl.group);
    pass.setVertexBuffer(1, fl.tProps);
    drawRuns(pass, models, fl.tRuns);
  end;
end;

procedure TAirfieldLayer.drawShadow(pass: Variant; c: Integer; f: Variant);
begin
  if c > 1 then exit;
  var nf := 0;
  if showProps then nf := ArrLen(drawList);
  var extra := NewArr;
  for var si := 0 to ArrLen(sets) - 1 do if ArrLen(sets[si].tRuns) > 0 then extra.push(sets[si]);
  if (nf = 0) and (ArrLen(extra) = 0) then exit;
  pass.setPipeline(pPropsShadow);
  pass.setVertexBuffer(0, mVerts);
  pass.setIndexBuffer(mIdx, 'uint32');
  for var i := 0 to nf - 1 do
  begin
    var fl := drawList[i];
    pass.setBindGroup(1, fl.group);
    if Truthy(fl.pbuf) and Truthy(fl.runs) and (ArrLen(fl.runs) > 0) then
    begin
      pass.setVertexBuffer(1, fl.pbuf);
      drawRuns(pass, models, fl.runs);
    end;
    if Truthy(fl.tProps) and Truthy(fl.tRuns) and (ArrLen(fl.tRuns) > 0) then
    begin
      pass.setVertexBuffer(1, fl.tProps);
      drawRuns(pass, models, fl.tRuns);
    end;
  end;
  for var si := 0 to ArrLen(extra) - 1 do
  begin
    var S := extra[si];
    pass.setBindGroup(1, S.group);
    if Truthy(S.tProps) then
    begin
      pass.setVertexBuffer(1, S.tProps);
      drawRuns(pass, models, S.tRuns);
    end;
  end;
end;

procedure TAirfieldLayer.drawTransparent(pass, f: Variant);
begin
  var all := Arr([liveF]).concat(sets);
  for var li := 0 to ArrLen(all) - 1 do
  begin
    var L := all[li];
    if not (JNum(L.tNLights) > 0) then continue;
    pass.setPipeline(pLights);
    pass.setBindGroup(1, L.group);
    pass.setVertexBuffer(0, L.tLights);
    pass.draw(6, L.tNLights);
  end;
  if ownDraw > 0 then
  begin
    pass.setPipeline(pLights);
    pass.setBindGroup(1, own.group);
    pass.setVertexBuffer(0, own.lbuf);
    pass.draw(6, ownDraw);
  end;
  if (ArrLen(drawList) = 0) or (not showLights) then exit;
  pass.setPipeline(pLights);
  for var i := 0 to ArrLen(drawList) - 1 do
  begin
    var fl := drawList[i];
    if not Truthy(fl.lbuf) then continue;
    pass.setBindGroup(1, fl.group);
    pass.setVertexBuffer(0, fl.lbuf);
    pass.draw(6, fl.nLights);
  end;
  for var i := 0 to ArrLen(drawList) - 1 do
  begin
    var fl := drawList[i];
    if not Truthy(fl.tNLights) then continue;
    pass.setBindGroup(1, fl.group);
    pass.setVertexBuffer(0, fl.tLights);
    pass.draw(6, fl.tNLights);
  end;
end;

end.
