unit sw.canopy.system;

// 1:1 port of NativeJS/src/canopy/system.js
// The canopy weather system (CanopyWeatherSystem): water on the outside of
// the aircraft's glass, made by the weather, moved by gravity and the
// airflow, drawn by the glass shader.
//
// Integration (main): made once with the renderer's device, pushed to
// renderer.layers (its `encode` runs the drops on the GPU before the frame)
// and given to renderer.setCanopy (the glass shader reads its water map,
// the renderer's drawCanopyRefraction bends the view through the drops). Each
// frame main calls update(dt, env) with what the aircraft and the weather
// say, in the aircraft's body frame (x right, y up, -z forward):
//   rain     0..1, the liquid rain where the aircraft is (weather)
//   kt       indicated airspeed (kt)
//   airBody  the air's velocity past the aircraft (m/s)
//   gBody    gravity (m/s²), downBody its direction
//   accBody  the aircraft's acceleration (m/s²)
//   tempC    the outside air temperature (for the effects to come)
// The flight model and the weather are only read.
//
// The effects (sw.canopy.rain_effect) each write their share of the frame's
// uniform; ice, fog, snow and wipers can be added the same way.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.webgpu, sw.render.renderer, sw.canopy.config, sw.canopy.rain_effect,
  sw.canopy.physics, sw.canopy.drops;

type
  TCanopyWeatherSystem = class(TCanopyBase)
  public
    device: Variant;
    cfg: Variant;
    rainFx: TCanopyRainEffect;
    // the effects, in the order they update
    effects: array of TCanopyEffect;
    u: Variant;
    fr: TCanopyFrame;  // JS frame
    seed: Integer;
    // drops may be on the glass
    active: Boolean;
    // the map and the pool need clearing
    dirty: Boolean;
    clean: Boolean;
    // the renderer, told when the map changes (setCanopy)
    renderer: TRenderer;
    n, mapSize: Integer;  // JS n, size
    simLayout, pBin, pMerge, pAdvance, mapLayout, pFade, pTrail, pDrop: Variant;
    drops, grid, gain, counter, ubuf, map, simGroup, mapGroup: Variant;
    // device: the renderer's GPUDevice; acfg: sw.canopy.config settings
    constructor Create(adevice, acfg: Variant);
    // the quality's numbers (CANOPY_QUALITY)
    function q: Variant;
    // New settings; a new quality makes a new pool and map.
    procedure setConfig(acfg: Variant);
    // Dry glass (a new flight).
    procedure reset;
    procedure pipes;
    procedure build;
    // Hands the system to the renderer (and back when the map changes).
    procedure attach(arenderer: TRenderer);
    // One frame of the effects on the CPU: what to put down, how the panes feel.
    procedure update(dt: Float; env: TCanopyEnv);
    // The glass shader's P.canopy: film, refraction this frame, on.
    function planeVec(inside: Boolean): TVec; override;
    function refractNow(inside: Boolean): Boolean; override;
    // renderer layer: the drops' step and the water map, before the frame
    procedure encode(enc, f: Variant); override;
  end;

implementation

const
  // grid cells across a pane, for finding drops that touch (a cell some 5 mm)
  GRID_N = 256;
  // this long without rain (s) and every drop has run off or dried: the work stops
  IDLE_S = 420;
  WG = 64;

constructor TCanopyWeatherSystem.Create(adevice, acfg: Variant);
begin
  device := adevice;
  &label := 'Scheibe';
  hasEncode := true;
  cfg := ObjAssign(NewObj, acfg);
  rainFx := TCanopyRainEffect.Create;
  effects := [rainFx];
  u := F32(24);
  fr := TCanopyFrame.Create;
  fr.spawn := [0.0, 0.0, 0.0];
  fr.rain := 0;
  seed := 1;
  active := false;
  dirty := true;
  clean := false;
  renderer := nil;
  drops := JNull; grid := JNull; gain := JNull; counter := JNull; ubuf := JNull; map := JNull;
  pipes;
  build;
end;

function TCanopyWeatherSystem.q: Variant;
begin
  result := OrElse(CANOPY_QUALITY[JStr(cfg.quality)], CANOPY_QUALITY.high);
end;

procedure TCanopyWeatherSystem.setConfig(acfg: Variant);
begin
  var rebuild := not SameValue(acfg.quality, cfg.quality);
  cfg := ObjAssign(NewObj, acfg);
  if rebuild then build;
  if not Truthy(acfg.on) then dirty := true;
end;

procedure TCanopyWeatherSystem.reset;
begin
  for var e in effects do e.reset;
  active := false;
  dirty := true;
end;

procedure TCanopyWeatherSystem.pipes;
begin
  var d := device;
  var sim := d.createShaderModule(ShaderDesc(DROPS_SIM, 'canopy drops'));
  var ents := Arr([O(['binding', 0, 'visibility', SS_COMPUTE, 'buffer', O(['type', 'uniform'])])]);
  for var b := 1 to 4 do ents.push(O(['binding', b, 'visibility', SS_COMPUTE, 'buffer', O(['type', 'storage'])]));
  simLayout := d.createBindGroupLayout(O(['entries', ents]));
  var cl := d.createPipelineLayout(O(['bindGroupLayouts', Arr([simLayout])]));
  var comp := function (const entryPoint: String): Variant
    begin
      result := d.createComputePipeline(O(['label', 'canopy ' + entryPoint, 'layout', cl, 'compute', O(['module', sim, 'entryPoint', entryPoint])]));
    end;
  pBin := comp('bin');
  pMerge := comp('merge');
  pAdvance := comp('advance');

  var mp := d.createShaderModule(ShaderDesc(DROPS_MAP, 'canopy map'));
  mapLayout := d.createBindGroupLayout(O(['entries', Arr([
    O(['binding', 0, 'visibility', SS_VERTEX or SS_FRAGMENT, 'buffer', O(['type', 'uniform'])]),
    O(['binding', 1, 'visibility', SS_VERTEX, 'buffer', O(['type', 'read-only-storage'])])])]));
  var ml := d.createPipelineLayout(O(['bindGroupLayouts', Arr([mapLayout])]));
  var draw := function (const vs, fs: String; blend: Variant; writeMask: Integer): Variant
    begin
      result := d.createRenderPipeline(O([
        'label', 'canopy ' + fs,
        'layout', ml,
        'vertex', O(['module', mp, 'entryPoint', vs]),
        'fragment', O(['module', mp, 'entryPoint', fs, 'targets', Arr([O(['format', 'rg16float', 'blend', blend, 'writeMask', writeMask])])]),
        'primitive', O(['topology', 'triangle-list'])]));
    end;
  // the film fades, the heights are cleared (dst x the blend constant)
  pFade := draw('vs_full', 'fs_fade', O([
    'color', O(['srcFactor', 'zero', 'dstFactor', 'constant', 'operation', 'add']),
    'alpha', O(['srcFactor', 'zero', 'dstFactor', 'one', 'operation', 'add'])]), $F);
  // trails add to the film, drops keep the highest water
  pTrail := draw('vs_trail', 'fs_trail', O([
    'color', O(['srcFactor', 'one', 'dstFactor', 'one', 'operation', 'add']),
    'alpha', O(['srcFactor', 'one', 'dstFactor', 'one', 'operation', 'add'])]), $2);
  pDrop := draw('vs_drop', 'fs_drop', O([
    'color', O(['srcFactor', 'one', 'dstFactor', 'one', 'operation', 'max']),
    'alpha', O(['srcFactor', 'one', 'dstFactor', 'one', 'operation', 'max'])]), $1);
end;

procedure TCanopyWeatherSystem.build;
begin
  var d := device;
  for var b in [drops, grid, gain, counter, ubuf, map] do if Truthy(b) then b.destroy();
  var qq := q;
  n := qq.drops;
  mapSize := qq.map;
  var S := BU_STORAGE or BU_COPY_DST;
  drops := d.createBuffer(O(['size', n * 32, 'usage', S, 'label', 'canopy drops']));
  grid := d.createBuffer(O(['size', 3 * GRID_N * GRID_N * 4, 'usage', S, 'label', 'canopy grid']));
  gain := d.createBuffer(O(['size', n * 4, 'usage', S, 'label', 'canopy gain']));
  counter := d.createBuffer(O(['size', 16, 'usage', S, 'label', 'canopy counter']));
  ubuf := d.createBuffer(O(['size', u.byteLength, 'usage', BU_UNIFORM or BU_COPY_DST]));
  map := d.createTexture(O([
    'size', Arr([3 * mapSize, mapSize]), 'format', 'rg16float', 'label', 'canopy water',
    'usage', TU_RENDER_ATTACHMENT or TU_TEXTURE_BINDING]));
  mapView := map.createView();
  var bufs := Arr([ubuf, drops, grid, gain, counter]);
  var ents := NewArr;
  for var b := 0 to 4 do ents.push(O(['binding', b, 'resource', O(['buffer', bufs[b]])]));
  simGroup := d.createBindGroup(O(['layout', simLayout, 'entries', ents]));
  mapGroup := d.createBindGroup(O(['layout', mapLayout, 'entries', Arr([
    O(['binding', 0, 'resource', O(['buffer', ubuf])]), O(['binding', 1, 'resource', O(['buffer', drops])])])]));
  dirty := true;
  if renderer <> nil then renderer.setCanopy(Self);
end;

procedure TCanopyWeatherSystem.attach(arenderer: TRenderer);
begin
  renderer := arenderer;
  arenderer.setCanopy(Self);
end;

procedure TCanopyWeatherSystem.update(dt: Float; env: TCanopyEnv);
begin
  if not Truthy(cfg.on) then
  begin
    active := false;
    exit;
  end;
  var stp: Float;
  asm @stp = Math.min(Math.max(@dt || 0, 0), 0.1); end;
  var c := ObjAssign(ObjAssign(NewObj, cfg), O(['density', q.density]));
  for var e in effects do e.update(stp, env, c, fr);
  if fr.spawn[0] + fr.spawn[1] + fr.spawn[2] > 0 then active := true
  else if rainFx.dry > IDLE_S then active := false;
  var faces := faceForces(env.gBody, env.accBody, env.airBody);
  for var k := 0 to 2 do
  begin
    var f := faces[k];
    u.set(Arr([f.g[0], f.g[1], f.air[0], f.air[1]]), k * 4);
  end;
  var ab := env.airBody;
  var speed := Hypot3(ab[0], ab[1], ab[2]);
  u.set(Arr([fr.spawn[0], fr.spawn[1], fr.spawn[2], fr.rain]), 12);
  seed := (seed mod 1000003) + 1;
  u.set(Arr([stp, seed, n, GRID_N]), 16);
  // the film dries in a second or so, faster in the airflow
  var mg := 0;
  if Truthy(q.merge) then mg := 1;
  u.set(Arr([Exp(-stp / RT(1.2 / (1 + speed / 25))), speed, mapSize, mg]), 20);
end;

function TCanopyWeatherSystem.planeVec(inside: Boolean): TVec;
begin
  var on := Truthy(cfg.on) and active;
  var w: Float := 0;
  if on then w := rainFx.wet;
  var rf: Float := 0;
  if on and refractNow(inside) then rf := JNum(q.refract);
  var o: Float := 0;
  if on then o := 1;
  result := [w, rf, o, 0];
end;

function TCanopyWeatherSystem.refractNow(inside: Boolean): Boolean;
begin
  result := Truthy(cfg.on) and active and inside and (JNum(q.refract) > 0);
end;

procedure TCanopyWeatherSystem.encode(enc, f: Variant);
begin
  if not Truthy(cfg.on) then exit;
  // (once the last drops are gone: dry glass, and nothing to do until it rains)
  if dirty or ((not active) and (not clean)) then
  begin
    enc.clearBuffer(drops);
    enc.clearBuffer(gain);
    var p := enc.beginRenderPass(O(['colorAttachments', Arr([O(['view', mapView, 'loadOp', 'clear', 'storeOp', 'store', 'clearValue', Arr([0, 0, 0, 0])])])]));
    p.&end();
    dirty := false;
  end;
  clean := not active;
  if not active then exit;
  device.queue.writeBuffer(ubuf, 0, u);
  // (a frame without an update, paused: the drops stand still, the film stays)
  u.fill(0, 12, 15);
  u[16] := 0;
  u[20] := 1;
  var groups := (n + WG - 1) div WG;
  enc.clearBuffer(counter);
  var merge := Truthy(q.merge);
  if merge then enc.clearBuffer(grid);
  var cp := enc.beginComputePass(O(['label', 'canopy drops']));
  cp.setBindGroup(0, simGroup);
  if merge then
  begin
    cp.setPipeline(pBin);
    cp.dispatchWorkgroups(groups);
    cp.setPipeline(pMerge);
    cp.dispatchWorkgroups(groups);
  end;
  cp.setPipeline(pAdvance);
  cp.dispatchWorkgroups(groups);
  cp.&end();
  var rp := enc.beginRenderPass(O(['label', 'canopy water', 'colorAttachments', Arr([O(['view', mapView, 'loadOp', 'load', 'storeOp', 'store'])])]));
  rp.setBindGroup(0, mapGroup);
  rp.setPipeline(pFade);
  rp.setBlendConstant(Arr([0, u[20], 0, 0]));
  rp.draw(3);
  if Truthy(q.trails) then
  begin
    rp.setPipeline(pTrail);
    rp.draw(6, n * 4);
  end;
  rp.setPipeline(pDrop);
  rp.draw(6, n * 4);
  rp.&end();
end;

end.
