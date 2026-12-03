unit sw.selftest;

// Exposes ported functions on globalThis.__sw so Node scripts can compare
// them with the NativeJS originals (see CLAUDE.md, "Quick logic check").

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.detail.earcut, sw.aircraft.liveries, sw.airfield.models, sw.mvt, sw.render.instruments, sw.airframe, sw.aircraft.c172_model, sw.aircraft.spec, sw.aircraft.c172_spec, sw.aircraft.dr400_model, sw.aircraft.dr400_spec, sw.aircraft.b747_model, sw.aircraft.b747_deck, sw.aircraft.b747_build, sw.aircraft.b747_spec, sw.aircraft.fa18_model, sw.aircraft.fa18_pit, sw.aircraft.fa18_spec, sw.airports, sw.nav, sw.damage, sw.plane, sw.aircraft.b747_spec, sw.aircraft.fa18_spec, sw.gauges, sw.storm, sw.weather, sw.rain, sw.autopilot, sw.pose, sw.terrain.geoid, sw.airfield.geo, sw.airfield.field, sw.airfield.level, sw.airfield.traffic, sw.atc, sw.particles, sw.crash, sw.destruct, sw.birds, sw.mission, sw.career, sw.cockpit, sw.bindings, sw.input, sw.proxy, sw.radar, sw.snowmap, sw.snow_worker, sw.radar_worker, sw.live, sw.places, sw.workers, sw.water.snow, sw.water.spectrum, sw.terrain.tilebuild, sw.render.pit18, sw.render.shaders, sw.render.clouds_wgsl, sw.webgpu, sw.water.ocean_wgsl, sw.water.ocean, sw.render.renderer, sw.terrain.nightlights, sw.terrain.worker, sw.terrain.world, sw.render.particles, sw.render.rubble, sw.render.birds, sw.render.ao, sw.render.precip, sw.render.airfield, sw.render.clouds, sw.ui, sw.tutorial, sw.worldmap, sw.minimap, sw.touch, sw.weather_ui, sw.controls_ui, sw.career_ui, sw.hangar, sw.mission_ui, sw.audio.synth, sw.audio.params, sw.detail.buildings, sw.detail.trees, sw.detail.roads, sw.detail.cars, sw.detail.build, sw.detail.layer, sw.detail.shaders, sw.fg.xml, sw.fg.proxy, sw.fg.import, sw.fg.jsbsim, sw.fg.yasim, sw.fg.fit, sw.fg.model, sw.icing, sw.wake, sw.render.deck350, sw.canopy.consts, sw.canopy.glass, sw.canopy.drops, sw.aircraft.heli_model, sw.aircraft.heli_spec, sw.aircraft.a350_model, sw.aircraft.a350_deck, sw.aircraft.a350_spec;

procedure ExportForTests;

implementation

function t_earcut(data, holes: Variant; dim: Integer): Variant;
begin
  result := earcut(TFloatArray(data), TIntArray(holes), dim);
end;

function t_liveryUniform(id, aircraft: String): Variant;
begin
  result := liveryUniform(id, aircraft);
end;

function t_cssColour(c: Variant): String;
begin
  result := cssColour(c);
end;

function t_packModels: Variant;
begin
  result := packModels;
end;

function t_mvtVector(data: Variant): Variant;
begin
  result := vector(decode(data, VEC_LAYERS));
end;

function t_raster(rings: Variant): Variant;
begin
  result := U8(256 * 256);
  mvtRaster(result, 256, 4096, rings, 7, 'max');
end;

function t_parseColour(s: Variant): Variant;
begin
  result := parseColour(s);
end;

function t_instruments: Variant;
begin
  result := NewObj;
  result.wgsl := INSTRUMENTS;
  result.font := FONT_DATA;
  result.title := packTitle('KESTRALIS');
  result.sid := sid('MASTER CAUTION');
end;

function plainModel(m: TModel): Variant;
begin
  result := NewArr;
  for var p in m.pieces do
  begin
    var o := NewObj;
    o.name := p.name;
    o.group := p.group;
    o.parent := p.parent;
    o.pivot := p.pivot;
    o.axis := p.axis;
    o.anim := p.anim.kind;
    o.role := p.role.id;
    o.roleArg := p.role.arg;
    o.vis := p.vis;
    o.glass := p.glass;
    o.occluder := p.occluder;
    o.hotspot := p.hotspot;
    o.cut := p.cut;
    o.pos := p.mesh.pos; o.nrm := p.mesh.nrm; o.col := p.mesh.col; o.uv := p.mesh.uv; o.mat := p.mesh.mat; o.idx := p.mesh.idx;
    result.push(o);
  end;
end;

function t_buildC172(ao: Boolean): Variant;
begin
  var o: TC172Opts;
  o.noAo := not ao;
  result := plainModel(buildC172(o));
end;

function t_c172Window(p: Variant): Float;
begin
  result := c172Window(TVec(p));
end;

function t_c172Spec: Variant;
begin
  result := C172;
end;

function t_airframeContacts(s: Variant): Variant;
begin
  result := airframeContacts(s);
end;

function t_flapFrac(s: Variant; n: Integer): Float;
begin
  result := flapFrac(s, n);
end;

function t_buildDr400(ao: Boolean): Variant;
begin
  var o: TDr400Opts;
  o.noAo := not ao;
  result := plainModel(buildDr400(o));
end;

function t_buildHeli(ao: Boolean): Variant;
begin
  result := plainModel(sw.aircraft.heli_model.buildHeli);
end;

function t_seesHeli(e, d: Variant): Boolean;
begin
  result := sw.aircraft.heli_model.seesInside(TVec(e), TVec(d));
end;

function t_heliSpec: Variant;
begin
  result := HELI;
end;

function t_seesDr400(e, d: Variant): Boolean;
begin
  result := seesDr400(TVec(e), TVec(d));
end;

function t_seesC172(e, d: Variant): Boolean;
begin
  result := seesC172(TVec(e), TVec(d));
end;

function t_dr400Spec: Variant;
begin
  result := DR400;
end;

function t_b747Exterior(ao: Boolean): Variant;
begin
  var b := TBuilder.Create;
  sw.aircraft.b747_model.fuselage(b, nil);
  flightDeck(b);
  sw.aircraft.b747_model.wings(b);
  engines(b);
  sw.aircraft.b747_model.tail(b);
  sw.aircraft.b747_model.gear(b);
  if ao then bakeExteriorAo(b.pieces, false, nil);
  result := plainModel(TModel.finish(b.pieces));
end;

function t_buildB747(ao: Boolean): Variant;
begin
  var o: TB747Opts;
  o.noAo := not ao;
  result := plainModel(buildB747(o));
end;

function t_seesB747(e, d: Variant): Boolean;
begin
  result := seesB747(TVec(e), TVec(d));
end;

function t_b747Spec: Variant;
begin
  result := B747;
end;

function t_liningWindow(q: Variant): Float;
begin
  result := liningWindow(TVec(q));
end;

function t_b747Window(q: Variant): Float;
begin
  result := sw.aircraft.b747_model.window(TVec(q));
end;

function t_buildFa18(buf: Variant; ao, pit: Boolean): Variant;
begin
  var o: TFa18Opts;
  o.noAo := not ao;
  if pit then o.pit := buildPit;
  result := plainModel(buildFa18(parseModel(buf), o));
end;

function t_seesFa18(e, d: Variant): Boolean;
begin
  result := seesFa18(TVec(e), TVec(d));
end;

function t_fa18Spec: Variant;
begin
  result := FA18;
end;

function t_buildA350(buf: Variant; ao, deck: Boolean): Variant;
begin
  var o: TA350Opts;
  o.noAo := not ao;
  if deck then o.deck := buildDeck350;
  result := plainModel(buildA350(sw.aircraft.fa18_model.parseModel(buf, 'a350'), o));
end;

function t_seesA350(e, d: Variant): Boolean;
begin
  result := sw.aircraft.a350_deck.seesInside(TVec(e), TVec(d));
end;

function t_a350Spec: Variant;
begin
  result := A350;
end;

function t_parseAirports(t: String): Variant; begin result := parseAirports(t); end;
function t_searchAirports(a: Variant; q: String; n: Integer): Variant; begin result := searchAirports(a, q, n); end;
function t_runwayStarts(a: Variant): Variant; begin result := runwayStarts(a); end;
function t_parseNavaids(t: String): Variant; begin result := parseNavaids(t); end;
procedure t_setNavData(st, apts: Variant); begin setNavData(st, apts); end;
function t_near(lat, lon, r: Float; k: String): Variant; begin result := sw.nav.near(lat, lon, r, k); end;
function t_navReading(st: Variant; obs: Float; p: Variant): Variant; begin result := navReading(st, obs, TVec(p)); end;
function t_adfBearing(st: Variant; p: Variant; h: Float): Variant; begin result := adfBearing(st, TVec(p), h); end;
function t_freqText(st: Variant): String; begin result := freqText(st); end;
function t_stationLabel(st: Variant): String; begin result := stationLabel(st); end;
function t_bearing(a, b: Variant): Float; begin result := sw.nav.bearing(TVec(a), TVec(b)); end;
// a sequence of Radios.step calls: returns [label or null, obs] after each
function t_radioSteps(isAdf: Boolean; dirs: Variant; p: Variant): Variant;
begin
  var r := TRadios.Create;
  result := NewArr;
  for var i := 0 to ArrLen(dirs) - 1 do
  begin
    var st := r.step(isAdf, dirs[i], TVec(p));
    if Truthy(st) then result.push(Arr([stationLabel(st), r.obs])) else result.push(Arr([JNull, r.obs]));
  end;
end;

function tearOut(t: TTear): Variant;
begin
  result := Arr([t.n, t.d, t.mode, t.jag]);
end;

// The damage scenario of tools/cmp_damage.mjs (keep both in step).
function t_damageScenario: Variant;
begin
  var o: TC172Opts;
  o.noAo := true;
  var model := buildC172(o);
  var spec := C172;
  var span := JNum(spec.span);
  var d := TDamage.Create(spec, ArrLen(spec.gear));
  d.wing[0] := span * 0.6;
  d.wingTear[1] := wingBreak(spec, 1, span * 0.7, 0.3, 0.1, 0.2, NONE);
  d.aileron[1] := 0.5;
  d.flap[0] := 0;
  d.elevator[0] := 0;
  d.stab[1] := 0;
  d.fin := 0.6;
  d.rudder := 0.4;
  d.prop := 0.5;
  d.screen := 0.5;
  d.hull := 0.3;
  d.gear[1] := false;
  var wb := wingBreak(spec, 0, span * 0.5, -0.2, 0.05, 0.1, NONE);
  d.fold[0] := foldAt(spec, 0, span * 0.5, wb, NONE, span, true, 1000);
  d.fold[0].ang := 0.4;
  result := NewObj;
  var per := NewArr;
  for var p in model.pieces do
  begin
    var ts := d.tearsFor(p);
    per.push(Arr([p.name, d.hidden(p), tearOut(ts[0]), tearOut(ts[1]), d.jagFor(p)]));
  end;
  result.per := per;
  result.report := d.report;
  result.torn := d.torn;
  result.broken := d.broken;
  result.lost := d.wingLost(span * 0.3);
  result.ail := Arr([d.aileronFrac(span * 0.5), d.aileronFrac(span * 0.9)]);
  result.foldMat := foldMat(d.fold[0]);
  result.fold := Arr([d.fold[0].pivot, d.fold[0].axis, d.fold[0].rate]);
  result.tailBreak := tearOut(tailBreak(spec, 3, 0.1, 0.2, 0.15));
  result.hard := Arr([hardGroup(0), hardGroup(1), hardGroup(2), hardGroup(3), hardGroup(5), hardGroup(6)]);
  var c := d.clone;
  result.clone := Arr([c.wing, c.report, c.broken]);
  // the parts that fall off
  var sh := TSheds.Create(7);
  var poses := NewArr;
  for var i := 0 to model.pieces.Length - 1 do
  begin
    var m: TFloatArray := [1.0, 0, 0, 0, 0, 1.0, 0, 0, 0, 0, 1.0, 0, 0, 0, 0, 1.0];
    poses.push(m);
  end;
  var pos := llaToPos(0.8, 0.15, 300);
  var rot: TQuat := [0.1, 0.2, 0.05, 0.97];
  rot := qNormalize(rot);
  var vel: TVec := [20.0, -5.0, 30.0];
  var sel := NewObj; sel.group := G_LWING;
  var n1 := sh.spawn(shedReq(sel, d.stump(0).flip, [0.0, 2.0, 0.0], 3), d, model.pieces, poses, pos, rot, vel);
  var sel2 := NewObj; sel2.role := 'Rudder';
  var ex := NewObj; ex.rigid := true;
  var n2 := sh.spawn(shedReq(sel2, NONE, [1.0, 0.0, 0.0], 1, ex), d, model.pieces, poses, pos, rot, vel);
  var sel3 := NewObj; sel3.groupAll := G_TAIL;
  var cr := NewObj; cr.site := pos; cr.carry := vel; cr.power := 1.2; cr.speed := 40; cr.heavy := false; cr.burn := true;
  cr.omega := [0.1, 0.2, 0.3];
  var ex3 := NewObj; ex3.crash := cr;
  var n3 := sh.spawn(shedReq(sel3, NONE, [0.0, 0.0, 0.0], 2, ex3), d, model.pieces, poses, pos, rot, vel);
  result.spawned := Arr([n1, n2, n3]);
  var gh := posToLla(pos)[2] - 40;
  var ground := function (lat, lon: Float): Variant
    begin
      result := NewObj;
      result.h := gh;
      result.water := false;
    end;
  var gv: Variant;
  asm @gv = @ground; end;
  for var k := 0 to 299 do sh.update(0.05, gv);
  var its := NewArr;
  for var i := 0 to ArrLen(sh.items) - 1 do
  begin
    var it := sh.items[i];
    its.push(Arr([it.pos, it.vel, it.rot, it.omega, it.resting, it.bounces, it.burn, it.radius, it.scuff, it.seed]));
  end;
  result.items := its;
  var dl := sh.drawList(add(pos, [10.0, 0.0, 0.0]));
  var dls := NewArr;
  for var i := 0 to ArrLen(dl) - 1 do dls.push(Arr([dl[i].piece, dl[i].model, dl[i].jag]));
  result.draw := dls;
  var fd := foldDrawList(d, model.pieces, poses, [1.0, 0, 0, 0, 0, 1.0, 0, 0, 0, 0, 1.0, 0, 5.0, 0, 0, 1.0]);
  var fds := NewArr;
  for var i := 0 to ArrLen(fd) - 1 do fds.push(Arr([fd[i].piece, fd[i].model, tearOut(asTear(fd[i].tears[0])), tearOut(asTear(fd[i].tears[1]))]));
  result.foldDraw := fds;
end;

function specByName(const n: String): TSpec;
begin
  if n = 'c172' then result := C172
  else if n = 'dr400' then result := DR400
  else if n = 'b747' then result := B747
  else if n = 'heli' then result := HELI
  else if n = 'a350' then result := A350
  else result := FA18;
end;

function planeState(p: TPlane; res: Variant): Variant;
begin
  result := NewObj;
  result.pos := p.pos; result.vel := p.vel; result.rot := p.rot; result.omega := p.omega;
  result.alpha := p.alpha; result.gLoad := p.gLoad; result.throttle := p.throttle; result.propRate := p.propRate;
  result.power := p.power; result.fuel := p.fuel; result.fuelFlow := p.fuelFlow; result.n1 := p.n1;
  result.flaps := p.flaps; result.slats := p.slats; result.gear := p.gear; result.onGround := p.onGround; result.onHull := p.onHull;
  result.stalled := p.stalled; result.compress := p.compress; result.wheelSpin := p.wheelSpin; result.wheelRot := p.wheelRot;
  result.head := p.head; result.sf := p.sf; result.trim := p.trim; result.gust := p.gust; result.gustRot := p.gustRot;
  result.notes := p.notes; result.shed := ArrLen(p.shed); result.wing := p.dmg.wing; result.vibe := p.vibe;
  result.running := p.running; result.cranking := p.cranking; result.volts := p.sys.elec.volts; result.charge := p.sys.elec.charge;
  result.ias := p.ias; result.burner := p.burner; result.reverser := p.reverser; result.spoilers := p.spoilers;
  result.hull := p.dmg.hull; result.screen := p.dmg.screen; result.fatigue := p.dmg.fatigue; result.report := p.dmg.report;
  result.crumple := p.dmg.crumple; result.fold := Arr([p.dmg.fold[0].on, p.dmg.fold[1].on]);
  result.anim := p.animState;
  result.ice := Arr([p.ice.wingMm, p.ice.pitot, p.ice.carb, p.ice.screen]);
  result.mass := p.mass;
  result.stallA := p.stallAlpha;
  if Truthy(res) then result.crash := Arr([res.cause, res.pos, res.water]) else result.crash := JNull;
end;

// tools/cmp_plane.mjs: the same flight run in sw.plane (o: see the JS)
function t_planeSim(o: Variant): Variant;
begin
  var spec: TSpec;
  if Truthy(o.specObj) then spec := o.specObj else spec := specByName(JStr(o.spec));
  var p: TPlane;
  if JStr(o.mode) = 'ground' then p := TPlane.spawnGround(spec, o.lat, o.lon, o.alt, o.heading)
  else p := TPlane.spawn(spec, o.lat, o.lon, o.alt, o.heading, o.speed);
  if Truthy(o.air) then p.air := TAir.Create(o.air);
  if Truthy(o.cold) then p.coldAndDark;
  if Truthy(o.start) then p.startEngine;
  if not IsUndef(o.configure) then p.configure(o.configure[0], o.configure[1], o.configure[2]);
  if Truthy(o.iceEnv) then
  begin
    p.iceEnv := new TIceEnv;
    p.iceEnv.oatC := o.iceEnv.oatC;
    p.iceEnv.wet := o.iceEnv.wet;
    p.iceEnv.humidity := o.iceEnv.humidity;
  end;
  if Truthy(o.heat) then
  begin
    p.pitotHeat := Truthy(o.heat.pitotHeat);
    p.antiIce := Truthy(o.heat.antiIce);
    p.carbHeat := Truthy(o.heat.carbHeat);
  end;
  if Truthy(o.wake) then
  begin
    p.wake := [];
    for var wi := 0 to ArrLen(o.wake) - 1 do
    begin
      var wv := o.wake[wi];
      var sg: TWakeSeg;
      asm @sg = @wv; end;
      p.wake.Add(sg);
    end;
  end;
  result := NewArr;
  var gg: TGauges := nil;
  if Truthy(o.gauges) then gg := TGauges.Create(p, JNum(o.gauges));
  var ap: TAutopilot := nil;
  var radios: TRadios := nil;
  if Truthy(o.ap) then
  begin
    ap := TAutopilot.Create;
    radios := TRadios.Create;
  end;
  var dt := JNum(o.dt);
  for var fi := 0 to ArrLen(o.frames) - 1 do
  begin
    var fr := o.frames[fi];
    var c := TControls.Create;
    c.pitch := JNum(OrElse(fr.pitch, 0)); c.roll := JNum(OrElse(fr.roll, 0)); c.yaw := JNum(OrElse(fr.yaw, 0));
    c.throttle := JNum(OrElse(fr.throttle, 0));
    c.throttleSet := Coalesce(fr.throttleSet, JNull);
    c.brake := Truthy(fr.brake); c.boost := Truthy(fr.boost); c.reverse := Truthy(fr.reverse); c.starter := Truthy(fr.starter);
    c.brakeLeft := JNum(OrElse(fr.brakeLeft, 0)); c.brakeRight := JNum(OrElse(fr.brakeRight, 0));
    var cmd := JStr(OrElse(fr.cmd, ''));
    if not IsUndef(fr.tow) then p.tow := fr.tow;
    if cmd = 'gear' then p.toggleGear
    else if cmd = 'flaps+' then p.setFlaps(1)
    else if cmd = 'flaps-' then p.setFlaps(-1)
    else if cmd = 'speedbrake' then p.toggleSpeedbrake
    else if cmd = 'park' then p.toggleParkingBrake
    else if cmd = 'stop' then p.stopEngine
    else if cmd = 'start' then p.startEngine
    else if cmd = 'bird' then p.birdStrike(fr.bird, JNum(fr.birdMass), 'gans')
    else if cmd = 'syncDg' then gg.syncDg(p)
    else if cmd = 'vacuum' then p.sys.fail.vacuum := true
    else if cmd = 'pitot' then p.sys.fail.pitot := true
    else if cmd = 'static' then p.sys.fail.staticPort := true
    else if cmd = 'clear' then begin p.sys.fail.pitot := false; p.sys.fail.staticPort := false; end
    else if cmd = 'master' then p.sys.elec.master := false
    else if cmd = 'ap' then ap.toggle(p, p.t)
    else if cmd = 'apHdg' then ap.stepHdg(JNum(fr.arg))
    else if cmd = 'apAlt' then begin for var q := 1 to Round(JNum(fr.arg)) do ap.stepAlt(true); end
    else if cmd = 'apAltDn' then begin for var q := 1 to Round(JNum(fr.arg)) do ap.stepAlt(false); end
    else if cmd = 'apVs' then ap.pressVert(Vert.Vs, p, p.t)
    else if cmd = 'vs' then begin for var q := 1 to Abs(Round(JNum(fr.arg))) do ap.stepVs(JNum(fr.arg) > 0); end
    else if cmd = 'apAltMode' then ap.pressVert(Vert.Alt, p, p.t)
    else if cmd = 'tune' then begin for var q := 1 to Round(JNum(fr.arg)) do radios.step(false, 1, p.pos); end
    else if cmd = 'tuneTo' then
    begin
      for var q := 1 to 60 do
      begin
        if Truthy(radios.nav) and (stationLabel(radios.nav) = JStr(fr.arg)) then break;
        radios.step(false, 1, p.pos);
      end;
    end
    else if cmd = 'apNav' then ap.pressLat(Lat.Nav, p, Truthy(radios.nav), p.t)
    else if cmd = 'apApr' then ap.pressLat(Lat.Apr, p, Truthy(radios.nav), p.t)
    else if cmd = 'apHdgMode' then ap.pressLat(Lat.Hdg, p, Truthy(radios.nav), p.t)
    else if cmd = 'at' then ap.toggleAt(p)
    else if cmd = 'spd' then begin for var q := 1 to Abs(Round(JNum(fr.arg))) do ap.stepSpd(JNum(fr.arg) > 0); end;
    var res: Variant := JNull;
    for var k := 0 to Round(JNum(fr.n)) - 1 do
    begin
      if ap <> nil then
      begin
        // (main builds the controls afresh each frame: the AP's last output is not the pilot's input)
        c.pitch := JNum(OrElse(fr.pitch, 0)); c.roll := JNum(OrElse(fr.roll, 0)); c.throttleSet := Coalesce(fr.throttleSet, JNull);
        ap.drive(dt, p, c, navOf(radios, p.pos), p.t);
      end;
      res := p.step(dt, c, o.world);
      if gg <> nil then gg.update(dt, p);
      if Truthy(res) then break;
    end;
    var stt := planeState(p, res);
    if gg <> nil then stt.gauges := gg.readings(p);
    if ap <> nil then
    begin
      var an := ap.annunciation;
      var hs := NewArr;
      for var id in ['ap', 'ap_hdg', 'ap_alt', 'ap_nav', 'ap_apr', 'ap_vs', 'ap_at'] do hs.push(ap.hotState(id));
      var nl: Variant := JNull;
      if Truthy(radios.nav) then nl := stationLabel(radios.nav);
      stt.ap := Arr([ap.on, an[0], an[1], hs, ap.offWhy, ap.hdg, ap.alt, ap.vs, ap.spd, nl, radios.obs]);
    end;
    result.push(stt);
    p.notes := [];
    if Truthy(res) then break;
  end;
end;

function vecOrNull(const v: TVec): Variant;
begin
  if v.Length = 0 then result := JNull else result := v;
end;

// tools/cmp_weather.mjs: the same scenario in sw.weather (keep both in step)
function t_weatherSim(o: Variant): Variant;
begin
  var w := TWeather.Create(JNum(o.clouds));
  w.doy := JNum(o.doy);
  w.groundAt := o.groundAt;
  var thunder := NewArr;
  var cb := procedure (d, pos, th: Variant)
    begin
      thunder.push(Arr([d, pos, th.delay, th.kind, th.power]));
    end;
  var cbv: Variant;
  asm @cbv = @cb; end;
  w.onLightning(cbv);
  if Truthy(o.preset) then w.preset(JStr(o.preset));
  var cam0 := llaToPos(o.lat, o.lon, o.alt);
  if Truthy(o.field) then w.stormField(cam0, JNum(o.field));
  if Truthy(o.squall) then w.placeSquall(cam0, o.squall[0], o.squall[1], o.squall[2]);
  if Truthy(o.super) then w.placeStorm(cam0, o.super[0], o.super[1], o.super[2], 'supercell');
  if Truthy(o.shower) then w.placeStorm(cam0, o.shower[0], o.shower[1], o.shower[2], 'shower');
  if Truthy(o.thunderCell) then w.placeStorm(cam0, o.thunderCell[0], o.thunderCell[1], o.thunderCell[2], 'thunder');
  if Truthy(o.live) then w.setLiveCells(o.live, true);
  if Truthy(o.radar) then w.applyRadar(o.radar, true);
  if not IsUndef(o.rainSet) then w.rainSet := o.rainSet;
  if Truthy(o.deckPlace) then w.deckPlace := o.deckPlace;
  if Truthy(o.snowMode) then w.snowMode := JStr(o.snowMode);
  if not IsUndef(o.freezing) then w.freezing := o.freezing;
  var plane := TPlane.spawn(C172, o.lat, o.lon, o.alt, 0.5, 50);
  result := NewArr;
  var glob := F32(8 * MAX_FLASHES);
  var segs := F32(8 * 2000);
  var steps := Round(JNum(o.steps)); var every := Round(JNum(o.every)); var dt := JNum(o.dt);
  for var k := 0 to steps - 1 do
  begin
    var f := k / steps;
    var cam := llaToPos(JNum(o.lat) + f * JNum(o.dLat), JNum(o.lon) + f * JNum(o.dLon), JNum(o.alt) + f * JNum(o.dAlt));
    if SameValue(o.strikeAt, k) then
    begin
      w.strike('ground', 4, 30, 0.1);
      w.strike('cloud', 6, 200, 0.3);
    end;
    if SameValue(o.liveAt, k) then w.setLiveCells(o.live2);
    if SameValue(o.radarAt, k) then w.applyRadar(Coalesce(o.radar2, JNull));
    if SameValue(o.radarOffAt, k) then w.applyRadar(JNull);
    if SameValue(o.metarAt, k) then w.applyLive(fromMetar(o.metar));
    if SameValue(o.presetAt, k) then w.preset('few');
    if Truthy(o.sun) then w.advance(dt, cam, TVec(o.sun)) else w.advance(dt, cam);
    plane.pos := cam;
    var agl := JNum(o.alt) - 200;
    var air := w.applyTo(plane, agl, w.time, k mod 5 = 0);
    if k mod every = 0 then
    begin
      var pts: TVecArray := [];
      for var i := 0 to 4 do pts.Add(llaToPos(JNum(o.lat) + (i - 2) * 0.05, JNum(o.lon) + (i mod 3 - 1) * 0.06, 300 + i * 900));
      var ng := w.lightning.globals(cam, dt, glob);
      var ns := w.lightning.segments(cam, dt, segs);
      var e := NewObj;
      e.k := k;
      e.cells := w.cells; e.cloudOff := w.cloudOff; e.thermalOff := w.thermalOff; e.base := w.base; e.depth := w.depth;
      e.alto := w.altoHeight; e.ceil := w.cloudCeiling;
      e.deck := Arr([w.deck, w.deckFade, vecOrNull(w.deckAt), w.deckGround, w.deckGlobals]);
      e.rain := w.rain; e.snowNow := w.snowNow;
      e.radar := Arr([w.radarHere, w.radarInfo, vecOrNull(w.deckGoal), w.deckTau, w.rainSet, Assigned(w.radarCover), w.liveRaw, w.live]);
      var ph := w.glass.phases;
      e.glass := Arr([w.glass.wet, ph[0], ph[1], ph[2]]);
      e.air := Arr([air.sigmaW, air.sigmaH, air.lenW, air.lenH, air.draft, air.gust, air.rain, air.hail]);
      e.wind := plane.wind;
      e.ice := Arr([plane.iceEnv.oatC, plane.iceEnv.wet, plane.iceEnv.humidity]);
      if w.oroNow <> nil then e.oro := Arr([w.oroNow.w, w.oroNow.slope, w.oroNow.wave, w.oroNow.rotor, ArrLen(w.oro.heights)]) else e.oro := JNull;
      var lc := NewArr; var sh := NewArr; var ra := NewArr; var th := NewArr; var ats := NewArr;
      for var p in pts do
      begin
        var l := local(w, p, 300, w.time);
        lc.push(Arr([l.rain, l.cloud, l.sigma, l.draft, l.gust, l.hail]));
        sh.push(w.shadeAt(p));
        ra.push(w.rainAt(p, 300));
        th.push(w.thermal(p, 600, w.time));
        ats.push(w.&at(p, 50, w.time));
      end;
      e.local := lc; e.shade := sh; e.rainAt := ra; e.thermal := th; e.at := ats;
      var bd := NewArr;
      for var c in w.cells do bd.push(bound(c, w.cloudOff, [1.0, 0.0, 0.0], w.base));
      e.bound := bd;
      var fl := NewArr;
      for var i := 0 to ArrLen(w.lightning.flashes) - 1 do
      begin
        var x := w.lightning.flashes[i];
        fl.push(Arr([x.kind, x.age, x.&end, ArrLen(x.segs), x.strokes, x.power, x.vis]));
      end;
      e.flashes := fl;
      var ga := NewArr; asm @ga = Array.from(@glob); end;
      e.glob := Arr([ng, ga]);
      var sa := NewArr; asm @sa = Array.from((@segs).slice(0, @ns * 8)); end;
      e.segs := Arr([ns, sa]);
      var lv := NewArr;
      for var i := 0 to ArrLen(w.liveCells) - 1 do
      begin
        var c := w.liveCells[i];
        lv.push(Arr([c.at, c.rad, c.age, c.on, c.alive, c.len]));
      end;
      e.live := lv;
      e.summary := w.summary;
      e.presetName := w.presetName;
      result.push(e);
    end;
  end;
  var last := NewObj;
  last.thunder := thunder;
  result.push(last);
end;

function wfSeason(d: Float): Float; begin result := season(d); end;
function wfClimateLine(la, d: Float): Float; begin result := climateLine(la, d); end;
function wfSnowLine(m: String; la, d: Float; fz: Variant): Variant; begin result := sw.weather.snowLine(m, la, d, fz); end;
function wfSnowGlobals(m: String; la, d: Float; fz: Variant): Variant; begin result := sw.weather.snowGlobals(m, la, d, fz); end;
function wfFreezingGuess(m: String; la, d: Float): Float; begin result := freezingGuess(m, la, d); end;
function wfSnowCover(a, c, p, l: Float): Float; begin result := sw.weather.snowCover(a, c, p, l); end;
function wfClockAt(t: Float): Variant; begin result := clockAt(t); end;
function wfCompass(d: Float): String; begin result := compass(d); end;
function wfSolarHour(h, l: Float): Float; begin result := solarHour(h, l); end;
function wfParseCellKind(s: Variant): Variant;
begin
  var k := parseCellKind(s);
  if k = '' then result := JNull else result := k;
end;
function wfHazeFor(v: Variant; f: Boolean): Float; begin result := hazeFor(v, f); end;
function wfShash(x: Integer): Integer; begin result := shash(x); end;
function wfFromOpenMeteo(j: Variant): Variant; begin result := fromOpenMeteo(j); end;

function t_weatherFns: Variant;
begin
  asm
    @result = { season: @wfSeason, climateLine: @wfClimateLine, snowLine: @wfSnowLine, snowGlobals: @wfSnowGlobals,
      freezingGuess: @wfFreezingGuess, snowCover: @wfSnowCover, clockAt: @wfClockAt, compass: @wfCompass, solarHour: @wfSolarHour,
      parseCellKind: @wfParseCellKind, hazeFor: @wfHazeFor, shash: @wfShash, fromOpenMeteo: @wfFromOpenMeteo };
  end;
end;

var FPoseModel: TModel;

// pose() of the C172 model for a JS animation state
function t_poseC172(st: Variant): Variant;
begin
  if FPoseModel = nil then
  begin
    var o: TC172Opts;
    o.noAo := true;
    FPoseModel := buildC172(o);
  end;
  var ps := pose(FPoseModel.pieces, st);
  result := NewArr;
  for var m in ps do result.push(m);
end;

function t_poseVisible(rate: Variant): Variant;
begin
  if FPoseModel = nil then t_poseC172(NewObj);
  var b := propBlur(rate);
  result := NewArr;
  for var p in FPoseModel.pieces do result.push(visible(p, b));
end;

function t_geoidN(la, lo: Float): Float; begin result := geoidN(la, lo); end;
function t_toSeaLevel(v, n: Float): Float; begin result := toSeaLevel(v, n); end;
function t_ellipsoidal(la, lo: Float): Boolean; begin result := ellipsoidal(la, lo); end;
function t_fixEllipsoid(h: Variant; n, z, x, y: Integer): Boolean;
begin
  var id := TTileId.Create(z, x, y);
  result := fixEllipsoid(h, n, id);
end;

function t_afParseDb(t: String): Variant; begin result := sw.airfield.geo.parseDb(t); end;
// buildGeo with JS tiles [{id: {z, x, y}, vt}] and a JS height function
function t_afBuildGeo(db: Variant; idx: Integer; tiles: Variant; elev: Variant): Variant;
begin
  var tl := NewArr;
  for var i := 0 to ArrLen(tiles) - 1 do
  begin
    var o := NewObj;
    var id := TTileId.Create(tiles[i].id.z, tiles[i].id.x, tiles[i].id.y);
    asm (@o).id = @id; end;
    o.vt := tiles[i].vt;
    tl.push(o);
  end;
  var ef: THeightFn := nil;
  if Truthy(elev) then ef := function (lat, lon: Float): Variant begin result := CallFn(elev, lat, lon); end;
  result := buildGeo(db, idx, tl, ef);
end;
procedure t_afBuildGraph(g: Variant); begin buildGraph(g); end;
function t_afGeoTiles(apt: Variant): Variant;
begin
  result := NewArr;
  for var t in geoTiles(apt) do result.push(Arr([t.z, t.x, t.y]));
end;
function afNear(db: Variant; la, lo, r: Float): Variant; begin result := sw.airfield.geo.near(db, la, lo, r); end;
function afBearing(d: Variant): Float; begin result := sw.airfield.geo.bearing(TVec(d)); end;
function afAimDist(L: Float): Float; begin result := sw.airfield.geo.aimDist(L); end;
function t_afFns: Variant;
begin
  asm
    @result = {
      near: @afNear, owner: @owner, findApt: @findApt, reach: @reach, runwayMeta: @runwayMeta, normIdent: @normIdent,
      identHeading: @identHeading, surface: @surface, gPath: @gPath, gNearest: @gNearest, activeRunway: @activeRunway,
      onRunway: @onRunway, gLocal: @gLocal, gDir3: @gDir3, gLla: @gLla, gRel: @gRel, rwLocal: @rwLocal, rwEnd: @rwEnd,
      markScale: @markScale, hasLetter: @hasLetter, holdDist: @holdDist, clipRing: @clipRing,
      clipLine: @clipLine, inPoly: @inPoly, ringArea: @ringArea, segDist: @segDist, gatesOf: @gatesOf, bearing: @afBearing, aimDist: @afAimDist };
  end;
end;
function t_afGH(g: Variant; p: Variant; raw: Variant): Float; begin result := gH(g, TVec(p), raw); end;

function t_afBuildField(g, opts: Variant): Variant; begin result := buildField(g, opts); end;
function t_afMarkLayout(r: Variant): Variant; begin result := markLayout(r); end;

function t_afLevelGeo(g: Variant): Variant; begin result := levelGeo(g); end;
function t_afTerrainPatch(g, key: Variant): Variant; begin result := terrainPatch(g, key); end;
function t_afApplyLevel(ps: Variant; la, lo, raw: Float): Float; begin result := applyLevel(ps, la, lo, raw); end;
function t_afPatchTouches(p: Variant; a, b, c, d: Float): Boolean; begin result := patchTouches(p, a, b, c, d); end;

function moverOut(m: Variant): Variant;
begin
  result := Arr([m.id, m.ty, m.body, m.fin, m.phase, m.s, m.v, m.pos, m.hdg, m.alt, m.pitch, m.gear, m.stand, m.holdS, m.entryS, m.wait, m.stuck, m.refH]);
end;

// tools/cmp_traffic.mjs: the same run in sw.airfield.traffic
function t_trafficSim(g: Variant; seed, steps, every: Integer; dt, windFrom, wind, activity: Float; player, camRel: Variant): Variant;
begin
  var tr := TTraffic.Create(g, seed);
  result := NewArr;
  for var k := 0 to steps - 1 do
  begin
    tr.step(g, dt, windFrom, wind, activity, player);
    if k mod every = 0 then
    begin
      var ms := NewArr;
      for var i := 0 to ArrLen(tr.movers) - 1 do ms.push(moverOut(tr.movers[i]));
      result.push(Arr([k, ms, JsonParse(JsonStringify(tr.parked)), JsonParse(JsonStringify(tr.taken)), tr.active, tr.lock, tr.nextDep, tr.nextArr]));
    end;
  end;
  var o := NewObj; o.byMesh := NewMap; o.lights := NewArr;
  tr.draw(g, TVec(camRel), o);
  var bm: Variant;
  asm @bm = [...(@o).byMesh.entries()].sort((a, b) => a[0] - b[0]); end;
  result.push(Arr([bm, o.lights]));
  var socks := NewArr;
  var pushS: TPushFn := procedure (mesh: Integer; const o, x, y, z, tint: TVec)
    begin
      socks.push(Arr([mesh, o, x, y, z, tint]));
    end;
  windsocks(g, Arr([Arr([10.0, 20.0, 30.0]), Arr([-5.0, 3.0, 1.0])]), windFrom, wind, 33.3, pushS);
  result.push(socks);
end;

function t_pathOps(pts: Variant): Variant;
begin
  var ptsA: TVecArray := [];
  for var i := 0 to ArrLen(pts) - 1 do ptsA.Add(TVec(pts[i]));
  var p := TTaxiPath.Create(ptsA);
  result := Arr([p.pts, p.len, p.at(50), p.at(150), p.at(-5), p.bend(0, 60), p.bend(70, 60)]);
end;

function atcState(se: TAtcSession): Variant;
begin
  result := JsonParse(JsonStringify(Arr([se.phase, se.current, se.log, se.stats, se.assignedFt, se.devT, se.air, se.rand, se.destRwy])));
end;

// tools/cmp_atc.mjs: a session fed the same samples and answers
function t_atcSim(o, start, samples: Variant): Variant;
begin
  var se := TAtcSession.Create(o);
  result := NewArr;
  se.begin_(start, samples[0]);
  result.push(atcState(se));
  for var i := 1 to ArrLen(samples) - 1 do
  begin
    var sm := samples[i];
    if not IsUndef(sm.answer) then se.answer(Round(JNum(sm.answer)));
    se.update(JNum(sm.dt), sm);
    result.push(atcState(se));
  end;
end;
function t_atcFns: Variant;
begin
  asm @result = { speakable: @speakable, freq: @freq, runwayIntoWind: @runwayIntoWind, distM: @distM, voiceScore: @voiceScore, rankVoices: @rankVoices, pickVoice: @pickVoice }; end;
end;

// tools/cmp_crash.mjs: fly into the ground, then the crash site (keep in step)
function t_crashSim(o: Variant): Variant;
begin
  var spec := specByName(JStr(o.spec));
  var p := TPlane.spawn(spec, o.lat, o.lon, o.alt, o.heading, o.speed);
  if not IsUndef(o.fuel) then p.fuel := JNum(o.fuel);
  var c := TControls.Create;
  c.pitch := JNum(o.pitch);
  var res: Variant := JNull;
  for var k := 0 to 20000 do
  begin
    res := p.step(JNum(o.dt), c, o.world);
    if Truthy(res) then break;
  end;
  result := NewArr;
  if not Truthy(res) then exit;
  var model: TModel;
  if JStr(o.spec) = 'b747' then
  begin
    var bo: TB747Opts;
    bo.noAo := true;
    model := buildB747(bo);
  end else
  begin
    var co: TC172Opts;
    co.noAo := true;
    model := buildC172(co);
  end;
  var poses := NewArr;
  for var m in pose(model.pieces, p.animState) do poses.push(m);
  var sheds := TSheds.Create(3);
  var parts := TParticles.Create(4000);
  var gh := posToLla(TVec(res.pos))[2] - 1;
  var site := TCrashSite.Create(p, res, gh, model.pieces, poses, sheds, parts, Round(JNum(o.seed)), [3.0, 1.0, 0.0]);
  var groundV: Variant := o.groundFn;
  var pre := NewArr;
  for var i := 0 to ArrLen(sheds.items) - 1 do pre.push(Arr([sheds.items[i].pos, sheds.items[i].vel, sheds.items[i].omega, sheds.items[i].rot, sheds.items[i].seed, sheds.items[i].span, sheds.items[i].lo, sheds.items[i].hi, sheds.items[i].radius, sheds.items[i].origin, sheds.items[i].scuff, sheds.items[i].age]));
  result.push(pre);
  var dt := RT(1) / 30;
  for var k := 0 to 600 do
  begin
    site.update(dt);
    sheds.update(dt, groundV);
    parts.update(dt, [3.0, 1.0, 0.0]);
    if k mod 60 = 0 then
    begin
      var its := NewArr;
      for var i := 0 to ArrLen(sheds.items) - 1 do
      begin
        var it := sheds.items[i];
        its.push(Arr([it.pos, it.vel, it.burn, it.char, it.resting, it.group]));
      end;
      var pl := NewArr;
      for var i := 0 to ArrLen(parts.list) - 1 do
      begin
        var q := parts.list[i];
        pl.push(Arr([q.kind, q.pos, q.age, q.s0, q.s1, q.seed]));
      end;
      result.push(Arr([k, res.cause, site.ignited, site.fire, ArrLen(site.items), its, pl, ArrLen(site.pending)]));
    end;
  end;
end;
procedure t_shedsUpdate(items: Variant; dt: Float; ground: Variant);
begin
  var sh := TSheds.Create(1);
  sh.items := items;
  sh.update(dt, ground);
end;
// tools/cmp_destruct.mjs: trees knocked and blasted, buildings collapsed (keep in step)
var gDestructGround: Variant;
function JClone(v: Variant): Variant;
begin
  asm @result = JSON.parse(JSON.stringify(@v)); end;
end;
function t_destructGround(const p: TVec): Variant;
begin
  result := CallFn(gDestructGround, p);
end;
function t_destructSim(o: Variant): Variant;
begin
  result := NewArr;
  var dt := RT(1) / 30;
  var ft := TFallTrees.Create(Round(JNum(o.seed)));
  for var i := 0 to ArrLen(o.knocks) - 1 do
  begin
    var kn := o.knocks[i];
    ft.knock(kn.t, TVec(kn.push), JNum(kn.power), JNum(kn.delay), JNum(kn.scorch));
  end;
  var bl := ft.blast(o.trees, TVec(o.center), JNum(o.radius), JNum(o.gone));
  result.push(Arr([ArrLen(bl.shredded), ArrLen(bl.felled)]));
  for var k := 0 to 240 do
  begin
    var pf := ft.update(dt);
    if (k mod 20 = 0) or (ArrLen(pf) > 0) then result.push(Arr([k, pf, ft.rumble, JClone(ft.list)]));
  end;
  var rb := TRubble.Create(Round(JNum(o.seed)));
  gDestructGround := o.ground;
  var whole := NewArr;
  for var i := 0 to ArrLen(o.bldgs) - 1 do
  begin
    var b := o.bldgs[i];
    whole.push(rb.collapse(b.b, TVec(b.impact), TVec(b.vel), JNum(b.energy), JNum(b.need)));
  end;
  result.push(Arr([whole, ArrLen(rb.chunks), JClone(rb.chunks)]));
  for var k := 0 to 300 do
  begin
    var em := rb.update(dt, @t_destructGround);
    if k mod 30 = 0 then
    begin
      var fv := NewArr;
      var fm := rb.field;
      asm @fv = Array.from((@fm).entries()); end;
      result.push(Arr([k, em, rb.rumble, JClone(rb.chunks), fv]));
    end;
  end;
  var probes := NewArr;
  for var i := 0 to ArrLen(o.probes) - 1 do
    probes.push(Arr([overFootprint(o.bldgs[0].b, TVec(o.probes[i])), rb.pile(TVec(o.probes[i]))]));
  result.push(probes);
end;
// tools/cmp_birds.mjs: an aircraft flying through flocks (keep in step)
function t_birdsSim(o: Variant): Variant;
begin
  result := NewArr;
  var spec := specByName(JStr(o.spec));
  var sh := TBirdShape.&of(spec);
  result.push(Arr([sh.balls, sh.panels]));
  var bd := TBirds.Create(ToI32(o.seed));
  for var i := 0 to ArrLen(o.forced) - 1 do bd.forced.push(o.forced[i]);
  var plane := NewObj;
  plane.pos := TVec(o.pos).Copy(0, 3);
  plane.vel := o.vel;
  plane.rot := o.rot;
  plane.flying := true;
  plane.shape := sh;
  var dt := RT(1) / JNum(o.hz);
  var visDir := TVec(o.visDir);
  for var k := 0 to Round(JNum(o.steps)) do
  begin
    var cam := TVec(plane.pos);
    var st := bd.step(dt, cam, JStr(o.level), plane, o.env);
    if ArrLen(st) > 0 then result.push(Arr([k, JClone(st)]));
    if k mod Round(JNum(o.every)) = 0 then
    begin
      var inst := NewArr;
      bd.instances(cam, JNum(o.px), lambda (const rel: TVec; rad: Float): Boolean => dot(rel, visDir) > -rad, o.reach, o.pivots,
        procedure (mesh: Integer; const oo, x, y, z: TVec)
        begin
          inst.push(Arr([mesh, oo, x, y, z]));
        end);
      result.push(Arr([k, JClone(bd.flocks), bd.nextSpawn, bd.settled, bd.count, bd.nearest(cam), inst]));
    end;
    plane.pos := add(TVec(plane.pos), scale(TVec(plane.vel), dt));
  end;
end;
function t_birdWeights(p: Variant): Variant; begin result := Arr([weights(p), migrating(p), murmurationTime(p)]); end;
function t_birdVSlot(i: Integer; span: Float; ll: Boolean): TVec; begin result := vSlot(i, span, ll); end;
function t_birdHit(const sn: String; segs: Variant): Variant;
begin
  var sh := TBirdShape.&of(specByName(sn));
  result := NewArr;
  for var i := 0 to ArrLen(segs) - 1 do result.push(sh.hit(TVec(segs[i][0]), TVec(segs[i][1]), JNum(segs[i][2])));
end;
function t_birdThud(s: Variant): Float; begin result := thud(s); end;
// tools/cmp_mission.mjs (keep in step)
function t_missionNormalize(m: Variant): Variant;
begin
  try
    result := normalizeMission(m);
  except
    on e: Exception do result := 'ERR ' + e.Message;
  end;
end;
function t_missionRun(m, findAirport, samples: Variant; dt: Float): Variant;
begin
  result := NewArr;
  var rn: TMissionRunner;
  try
    rn := TMissionRunner.Create(m, findAirport);
  except
    on e: Exception do begin result.push('ERR ' + e.Message); exit; end;
  end;
  for var i := 0 to ArrLen(samples) - 1 do
  begin
    rn.update(dt, samples[i]);
    result.push(JClone(Arr([rn.phase, rn.t, rn.air, rn.idx, rn.wasGround, rn.lastVs, rn.touch, rn.msg, rn.msgT, rn.outcome, rn.objective, rn.target])));
  end;
end;
function t_missionMisc(m, findAirport, rwy, pts: Variant): Variant;
begin
  var rp := routePoints(m, findAirport);
  var fr := NewArr;
  for var i := 0 to ArrLen(pts) - 1 do fr.push(runwayFrame(rwy, JNum(pts[i][0]), JNum(pts[i][1])));
  var br := NewArr;
  for var i := 1 to ArrLen(pts) - 1 do br.push(Arr([distM(JNum(pts[i - 1][0]), JNum(pts[i - 1][1]), JNum(pts[i][0]), JNum(pts[i][1])), bearing(JNum(pts[i - 1][0]), JNum(pts[i - 1][1]), JNum(pts[i][0]), JNum(pts[i][1]))]));
  result := Arr([rp, routeLength(rp), fr, br]);
end;
function t_missionClock(t: Float): String; begin result := clock(t); end;
function t_sameRunway(a, b: Variant): Boolean; begin result := sameRunway(a, b); end;
function t_missionBuiltin: Variant; begin result := BUILTIN; end;
function t_missionStore(ops: Variant): Variant;
begin
  result := NewArr;
  for var i := 0 to ArrLen(ops) - 1 do
  begin
    var op := ops[i];
    var k := JStr(op[0]);
    if k = 'save' then result.push(saveMission(op[1]))
    else if k = 'delete' then deleteMission(JStr(op[1]))
    else if k = 'list' then result.push(customMissions)
    else if k = 'best' then result.push(bestOf(JStr(op[1])))
    else if k = 'record' then result.push(recordBest(JStr(op[1]), op[2]));
  end;
end;
// tools/cmp_career.mjs (keep in step)
function t_careerRecord(o, samples, envs: Variant; dt: Float): Variant;
begin
  result := NewArr;
  var rec: TFlightRecorder;
  if IsUndef(o) then rec := TFlightRecorder.Create else rec := TFlightRecorder.Create(o);
  for var i := 0 to ArrLen(samples) - 1 do
  begin
    var ev: Variant;
    if IsNullish(envs[i]) then ev := rec.update(dt, samples[i]) else ev := rec.update(dt, samples[i], envs[i]);
    result.push(JClone(Arr([ev, rec.blockS, rec.airS, rec.distNm, rec.maxAltFt, rec.maxMach, rec.tookOff, rec.wasGround, rec.airRun, rec.lastVs, rec.stopT, rec.from, rec.&to, rec.worthLogging])));
  end;
  result.push(JClone(rec.entry));
  result.push(JClone(rec.entry('aborted')));
  result.push(JClone(rec.finish));
  result.push(JClone(rec.finish));
end;
function critsJS(const cs: TCrits): Variant;
begin
  result := NewArr;
  for var c in cs do
  begin
    var o := NewObj;
    o.&label := c.&label; o.cur := c.cur; o.goal := c.goal; o.shown := c.fmt(c.cur);
    result.push(o);
  end;
end;
function licJS(st: TLicenceState): Variant;
begin
  result := NewObj;
  result.i := st.i;
  result.lic := st.lic.id;
  if Assigned(st.next) then result.next := st.next.id else result.next := JNull;
  result.crit := critsJS(st.crit);
  result.frac := st.frac;
end;
function t_careerOps(store, nowFn, ops: Variant): Variant;
begin
  result := NewArr;
  var c := TCareer.Create(store, nowFn);
  for var i := 0 to ArrLen(ops) - 1 do
  begin
    var op := ops[i];
    var k := JStr(op[0]);
    var r: Variant := JNull;
    try
      if k = 'commit' then r := c.commit(op[1])
      else if k = 'mission' then r := c.mission(JStr(op[1]), JStr(op[2]), op[3])
      else if k = 'check' then r := c.check(op[1])
      else if k = 'licence' then r := licJS(c.licence)
      else if k = 'export' then r := c.exportJson(JStr(op[1]))
      else if k = 'import' then r := c.importJson(JStr(op[1]))
      else if k = 'reset' then c.reset
      else if k = 'logbook' then r := c.logbook
      else if k = 'new' then c := TCareer.Create(store, nowFn);
    except
      on e: Exception do r := 'ERR ' + e.Message;
    end;
    result.push(JClone(Arr([k, r, c.d])));
  end;
end;
function t_careerMisc(fpms, airports, probes, adds, totals: Variant): Variant;
begin
  result := NewArr;
  var g := NewArr;
  for var i := 0 to ArrLen(fpms) - 1 do g.push(gradeTouchdown(JNum(fpms[i])));
  result.push(g);
  var na := NewArr;
  for var i := 0 to ArrLen(probes) - 1 do na.push(nearestAirport(airports, JNum(probes[i][0]), JNum(probes[i][1]), JNum(OrElse(probes[i][2], 6000))));
  result.push(na);
  var t := emptyTotals;
  var ts := NewArr;
  for var i := 0 to ArrLen(adds) - 1 do begin t := addFlight(t, adds[i]); ts.push(t); end;
  result.push(ts);
  var lv := NewArr;
  for var i := 0 to ArrLen(totals) - 1 do
  begin
    var tt := totals[i][0]; var cc := totals[i][1];
    var lics := NewArr;
    for var l in LICENCES do lics.push(Arr([l.id, l.short, l.title, l.desc, critsJS(l.req(tt, cc)), fraction(l.req(tt, cc))]));
    var bs := NewArr;
    for var b in BADGES do bs.push(Arr([b.id, b.title, b.desc, b.test(tt, cc), b.prog(tt, cc)]));
    lv.push(Arr([licenceLevel(tt, cc), lics, bs]));
  end;
  result.push(lv);
  var hh := NewArr;
  for var x in [-100.0, 0.0, 29.0, 31.0, 3599.0, 3630.0, 86399.0] do hh.push(hhmmDur(x));
  hh.push(hhmmDur(Undefined));
  result.push(hh);
  result.push(Arr([GRADE_TEXT, RESULT_TEXT, GRADES]));
  var ls := localStore('x-test');
  ls.&set('a', 5);
  var a1 := ls.get('a');
  ls.del('a');
  result.push(Arr([a1, ls.get('a'), ls.get('none')]));
  var ms := memoryStore;
  ms.&set('k', 12);
  result.push(Arr([ms.get('k'), ms.get('none'), ms.map.size]));
end;
// tools/cmp_cockpit.mjs (keep in step)
function t_cockpit(name: String; buf, posesV, rays, eyes, adapts, wheels: Variant): Variant;
begin
  result := NewArr;
  var model: TModel;
  if name = 'c172' then begin var o: TC172Opts; o.noAo := true; model := buildC172(o); end
  else if name = 'dr400' then begin var o: TDr400Opts; o.noAo := true; model := buildDr400(o); end
  else if name = 'b747' then begin var o: TB747Opts; o.noAo := true; model := buildB747(o); end
  else begin var o: TFa18Opts; o.noAo := true; o.pit := buildPit; model := buildFa18(parseModel(buf), o); end;
  var spec := specByName(name);
  var sees: Variant;
  if name = 'c172' then asm @sees = @seesC172; end
  else if name = 'dr400' then asm @sees = @seesDr400; end
  else if name = 'b747' then asm @sees = @seesB747; end
  else asm @sees = @seesFa18; end;
  var poses: array of TMat4;
  for var i := 0 to ArrLen(posesV) - 1 do poses.Add(TMat4(posesV[i]));
  var ctr := cockpitControls(spec, model.pieces);
  var hs := animatedHotspots(ctr, poses);
  var bl := blockers(model.pieces);
  var blp := NewArr;
  for var i := 0 to ArrLen(bl) - 1 do
    blp.push(Arr([bl[i].i, bl[i].lo, bl[i].hi, JArrayCtor.from(bl[i].tri), bl[i].chunks]));
  result.push(Arr([ctr, hs, blp]));
  var rs := NewArr;
  for var i := 0 to ArrLen(rays) - 1 do
  begin
    var o := TVec(rays[i][0]); var d := TVec(rays[i][1]);
    var dep := NewArr;
    for var b := 0 to ArrLen(bl) - 1 do
      if ArrLen(bl[b].tri) >= 9 then dep.push(triangleDepth(o, d, bl[b].tri, 0));
    rs.push(Arr([pick(hs, o, d), pickVisible(hs, poses, bl, o, d), nearTargets(hs, o, d, 0.35), occluded(poses, bl, o, d, 3), dep]));
  end;
  result.push(rs);
  var hd := THead.Create;
  var es := NewArr;
  for var i := 0 to ArrLen(eyes) - 1 do
  begin
    var e := eyes[i];
    if JStr(e[0]) = 'lean' then hd.leanBy(JNum(e[1]), JNum(e[2]))
    else if JStr(e[0]) = 'center' then hd.centerSeat
    else if IsUndef(e[4]) then es.push(hd.eye(spec, JNum(e[1]), JNum(e[2]), JNum(e[3])))
    else es.push(hd.eye(spec, JNum(e[1]), JNum(e[2]), JNum(e[3]), TVec(e[4])));
    es.push(Arr([hd.lean, hd.seat]));
  end;
  result.push(es);
  var ad := NewArr;
  for var i := 0 to ArrLen(adapts) - 1 do
  begin
    var a := adapts[i];
    ad.push(hd.adaptTo(spec, sees, look(JNum(a[0]), JNum(a[1])), JNum(a[2]), JNum(a[3]), JNum(a[4]), JNum(a[5])));
  end;
  result.push(ad);
  var ws := TWheelSteps.Create;
  var wr := NewArr;
  for var i := 0 to ArrLen(wheels) - 1 do wr.push(Arr([ws.steps(wheels[i][0], JNum(wheels[i][1])), ws.fraction]));
  result.push(wr);
  var hsAll := NewArr;
  for var i := 0 to ArrLen(hs) - 1 do hsAll.push(Arr([targetAction(hs[i]), actionsOf(hs[i]), &label(JStr(targetAction(hs[i])))]));
  result.push(hsAll);
  result.push(Arr([MOUSE_ACTIONS, LABELS, T_HOLD, tHold2('x'), T_WHEEL, &label('nope'), look(0.3, -0.2)]));
end;
// tools/cmp_bindings.mjs (keep in step)
function t_bindings(ops: Variant): Variant;
begin
  result := NewArr;
  var b := TBindings.Create;
  var changes := 0;
  b.onChange := procedure begin changes := changes + 1; end;
  for var i := 0 to ArrLen(ops) - 1 do
  begin
    var op := ops[i];
    var k := JStr(op[0]);
    var r: Variant := Undefined;
    if k = 'keyOf' then r := b.keyOf(JStr(op[1]))
    else if k = 'actionsOn' then r := b.actionsOn(op[1])
    else if k = 'mapKey' then r := b.mapKey(op[1])
    else if k = 'setKey' then r := b.setKey(JStr(op[1]), op[2])
    else if k = 'clearKey' then b.clearKey(JStr(op[1]))
    else if k = 'resetKey' then b.resetKey(JStr(op[1]))
    else if k = 'uses' then r := b.&uses(op[1])
    else if k = 'startCapture' then b.startCapture(JStr(op[1]), JStr(op[2]))
    else if k = 'cancelCapture' then b.cancelCapture
    else if k = 'captureKey' then r := b.captureKey(op[1])
    else if k = 'axisEvent' then b.axisEvent(op[1], op[2], op[3], JNum(op[4]))
    else if k = 'buttonEvent' then b.buttonEvent(op[1], op[2], op[3], Truthy(op[4]))
    else if k = 'poll' then b.poll(op[1])
    else if k = 'takeEdges' then r := b.takeEdges
    else if k = 'buttonHeld' then r := b.buttonHeld(JStr(op[1]))
    else if k = 'axis' then r := b.axis(JStr(op[1]))
    else if k = 'rawAxis' then r := b.rawAxis(JStr(op[1]))
    else if k = 'setAxisOpt' then b.setAxisOpt(JStr(op[1]), op[2])
    else if k = 'clearAxis' then b.clearAxis(JStr(op[1]))
    else if k = 'clearButton' then b.clearButton(JStr(op[1]))
    else if k = 'resetAll' then b.resetAll
    else if k = 'json' then r := b.json
    else if k = 'read' then b.&read(op[1])
    else if k = 'load' then
    begin
      b := TBindings.load(JStr(op[1]));
      b.onChange := procedure begin changes := changes + 1; end;
    end;
    var rm: Variant;
    var remap := b._remap;
    asm @rm = Array.from((@remap).entries()); end;
    result.push(JClone(Arr([k, r, b.keys, b.axes, b.buttons, rm, b.capture, b._edges, changes])));
  end;
end;
function t_bindMisc(codes, cases: Variant): Variant;
begin
  var kn := NewArr;
  for var i := 0 to ArrLen(codes) - 1 do kn.push(keyName(codes[i]));
  var av := NewArr;
  for var i := 0 to ArrLen(cases) - 1 do av.push(axisValue(cases[i][0], cases[i][1], JNum(cases[i][2])));
  var dd := NewArr;
  for var i := 0 to ArrLen(AXES) - 1 do dd.push(defaultDead(JStr(AXES[i].id)));
  dd.push(defaultDead('nope'));
  result := Arr([kn, av, dd, AXES, ACTIONS, DEFAULT_KEYS, action('gear'), action('nope')]);
end;
// tools/cmp_input.mjs (keep in step)
function t_input(target, bindJson, hooksJs, script, run: Variant): Variant;
begin
  result := NewArr;
  var bd := TBindings.Create;
  bd.&read(bindJson);
  var inp := TUserInput.Create(target, bd);
  if Truthy(hooksJs) then
  begin
    inp.hooks.down := lambda: Boolean => Truthy(CallFn(hooksJs.down));
    inp.hooks.up := procedure begin CallFn(hooksJs.up); end;
    inp.hooks.wheel := lambda (d: Float): Boolean => Truthy(CallFn(hooksJs.wheel, d));
    inp.hooks.moved := procedure begin CallFn(hooksJs.moved); end;
  end;
  var c := TControls.Create;
  for var i := 0 to ArrLen(script) - 1 do
  begin
    var op := script[i];
    var k := JStr(op[0]);
    if k = 'tick' then
    begin
      var extra := inp.apply(c);
      var ks, hk, dk, pt: Variant;
      var s1 := inp.keys; var s2 := inp.hotKeys; var s3 := inp.devKeys; var s4 := inp.ptrs;
      asm @ks = [...@s1]; @hk = [...@s2]; @dk = [...@s3]; @pt = [...(@s4).entries()]; end;
      result.push(JClone(Arr([c.pitch, c.roll, c.yaw, c.throttle, c.brake, c.brakeLeft, c.brakeRight, c.throttleSet, c.starter, c.reverse, c.boost,
        extra, inp.takePressed, inp.takeMouse, ks, hk, dk, inp.padAim, inp.cursor, pt, inp.pinch, inp.hotDown, inp.leanDrag, inp.lastDownHot])));
    end
    else if k = 'touch' then inp.touch := op[1]
    else if k = 'hotAdd' then inp.hotKeys.add(op[1])
    else if k = 'hotDel' then inp.hotKeys.delete(op[1])
    else if k = 'key' then inp.key(op[1])
    else if k = 'capture' then bd.startCapture('key', 'hud')
    else CallFn(run, op);
  end;
end;
function t_inputTables: Variant; begin result := Arr([PRESS_ACTIONS, ACTION_KEYS, PAD_SPEC]); end;
// tools/cmp_proxy.mjs
function t_proxy(cases: Variant): Variant;
begin
  result := NewArr;
  for var i := 0 to ArrLen(cases) - 1 do
    result.push(Arr([proxyTarget(cases[i][0], cases[i][1]), proxyUrl(JStr(cases[i][0]), cases[i][1]), proxyUrl(JStr(cases[i][0]), cases[i][1], '/x/p.php')]));
end;
function t_proxyFetch(service, params: Variant): Variant; begin result := proxyFetch(JStr(service), params); end;
// tools/cmp_radar.mjs
function t_radarAnalyse(z, gx0, gy0, w, h: Integer; dbz, cover, at: Variant): Variant;
begin
  result := analyse(TEcho.Create(z, gx0, gy0, w, h, dbz, cover), TVec(at));
end;
function t_radarMisc(rgba, coverObj, probes, blocks, pix: Variant): Variant;
begin
  var cv := TCover.Create(coverObj);
  var ca := NewArr;
  for var i := 0 to ArrLen(probes) - 1 do ca.push(cv.&at(JNum(probes[i][0]), JNum(probes[i][1])));
  var empty := TCover.Create;
  var bl := NewArr;
  for var i := 0 to ArrLen(blocks) - 1 do bl.push(TEcho.block(JNum(blocks[i][0]), JNum(blocks[i][1])));
  var e := TEcho.Create(6, 2048, 1280, 768, 768, F32(1), U8(1));
  var px := NewArr;
  for var i := 0 to ArrLen(pix) - 1 do
    px.push(Arr([e.deg(JNum(pix[i][0]), JNum(pix[i][1])), e.kmPx(JNum(pix[i][1])), e.local(JNum(pix[i][2]), JNum(pix[i][3])), toPx(6, JNum(pix[i][2]), JNum(pix[i][3])), distKm(TVec(pix[i][4]), TVec(pix[i][5]))]));
  var dk := NewArr;
  for var x := -5 to 60 do dk.push(deckAmount(x));
  result := Arr([JArrayCtor.from(decodeTile(rgba)), JArrayCtor.from(decodeCover(rgba)), ca, empty.&at(47, 8), bl, px, dk]);
end;
// tools/cmp_metar.mjs
function t_metar(vis, wxs, metars, list, probes: Variant): Variant;
begin
  var sm := NewArr;
  for var i := 0 to ArrLen(vis) - 1 do sm.push(statuteMiles(vis[i]));
  var mp := NewArr;
  for var i := 0 to ArrLen(wxs) - 1 do mp.push(metarPrecip(wxs[i]));
  var fm := NewArr;
  for var i := 0 to ArrLen(metars) - 1 do fm.push(fromMetar(metars[i]));
  var nm := NewArr;
  for var i := 0 to ArrLen(probes) - 1 do nm.push(Arr([nearestMetar(list, JNum(probes[i][0]), JNum(probes[i][1])), distKmLL(JNum(probes[i][0]), JNum(probes[i][1]), 47, 8)]));
  result := Arr([sm, mp, fm, nm, STATION_KM]);
end;
function t_loadLive(lat, lon: Float): Variant;
begin
  var w := TWeather.Create(0.3);
  result := w.loadLive(lat, lon).then(function (x: Variant): Variant
    begin
      result := JClone(Arr([w.clouds, w.cloudBase, w.cloudDepth, w.alto, w.storms, w.showersOnly, w.haze, w.windSpeed, w.windFrom, w.gusts, w.qnh, w.rainSet, w.freezing, w.live, w.liveStation, w.liveInfo, w.liveRaw, w.liveAt, w.liveTime]));
    end, function (e: Variant): Variant
    begin
      result := 'ERR ' + JStr(e.message);
    end);
end;
function t_runwayIndex(apts: Variant): Variant; begin result := runwayIndex(apts); end;
// tools/cmp_snowmap.mjs, tools/cmp_workers.mjs
function t_gridRead(n: Integer; chunks: Variant): Variant;
begin
  var g := TGridReader.Create(n);
  for var i := 0 to ArrLen(chunks) - 1 do g.feed(chunks[i]);
  var ok := g.finish;
  result := Arr([ok, g.row, g.bad, JArrayCtor.from(g.bits), g.done]);
end;
function t_snowMisc(bits, pts, ats, days, nows: Variant): Variant;
begin
  var co := NewArr;
  for var i := 0 to ArrLen(pts) - 1 do co.push(cellOf(JNum(pts[i][0]), JNum(pts[i][1])));
  var cl := NewArr;
  for var i := 0 to ArrLen(pts) - 1 do
  begin
    var c := cellOf(JNum(pts[i][0]), JNum(pts[i][1]));
    if Truthy(c) then cl.push(classAt(bits, Integer(c[0]), Integer(c[1]))) else cl.push(JNull);
  end;
  var maps := NewArr;
  for var i := 0 to ArrLen(ats) - 1 do maps.push(JArrayCtor.from(buildMap(bits, TVec(ats[i]))));
  var dw := NewArr;
  for var i := 0 to ArrLen(days) - 1 do dw.push(dayWeight(JNum(days[i][0]), JNum(days[i][1])));
  var ud := NewArr;
  for var i := 0 to ArrLen(nows) - 1 do ud.push(utcDay(JNum(nows[i][0]), Integer(nows[i][1])));
  result := Arr([co, cl, maps, dw, ud, SNOW_GRID, SNOW_N, SNOW_CELL, SNOW_MOVE]);
end;
procedure t_radarWorker; begin RadarWorkerMain; end;
procedure t_snowWorker; begin SnowWorkerMain; end;
// tools/cmp_live.mjs
function t_liveSim(batches, cams: Variant): Variant;
begin
  result := NewArr;
  var lt := TLiveTraffic.Create;
  var &out := NewObj;
  &out.byMesh := NewMap;
  &out.lights := NewArr;
  for var i := 0 to ArrLen(batches) - 1 do
  begin
    var b := batches[i];
    if Truthy(b.reports) then lt.take(parseAdsb(b.reports), JNum(b.now));
    lt.step(JNum(b.now), JNum(b.dt));
    lt.draw(TVec(cams[i mod ArrLen(cams)]), &out);
    var bm: Variant;
    var m := &out.byMesh;
    asm @bm = [...(@m).entries()]; end;
    result.push(JClone(Arr([lt.planes, bm, &out.lights])));
  end;
end;
function t_liveMisc(adsb, sizes: Variant): Variant;
begin
  var sz := NewArr;
  for var i := 0 to ArrLen(sizes) - 1 do sz.push(sizeOfType(JStr(sizes[i][0]), JStr(sizes[i][1])));
  result := Arr([parseAdsb(adsb), sz, RADIUS_NM, LIVE_PERIOD, DRAW_DIST]);
end;
function t_placeOf(rs: Variant): Variant;
begin
  result := NewArr;
  for var i := 0 to ArrLen(rs) - 1 do result.push(placeOf(rs[i]));
end;
function t_searchPlaces(q: Variant; n: Integer): Variant; begin result := searchPlaces(q, n); end;
function t_placeName(lat, lon: Float): Variant; begin result := placeName(lat, lon); end;
// QTX/test.html (the live services in the browser)
function t_spawnWorker(role: String): Variant; begin result := SpawnWorker(role); end;
function t_parseAdsb(j: Variant): Variant; begin result := parseAdsb(j); end;
// tools/cmp_ocean.mjs
function t_waterSnow(cases: Variant): Variant;
begin
  result := NewArr;
  for var i := 0 to ArrLen(cases) - 1 do
  begin
    var c := cases[i];
    result.push(Arr([waterSeason(JNum(c.doy)), waterClimateLine(JNum(c.lat), JNum(c.doy)), waterSnowLine(JStr(c.mode), JNum(c.lat), JNum(c.doy), c.fz),
      waterCover(JNum(c.alt), JNum(c.cs), JNum(c.pw), JNum(c.line)), waterSnowGlobals(JStr(c.mode), JNum(c.lat), JNum(c.doy), c.fz, JNum(c.amount)),
      waterFreezingLevel(JNum(c.t), JNum(c.alt)), waterDayOfYear(c.date)]));
  end;
end;
function t_ocean(steps, probes, ks: Variant): Variant;
begin
  result := NewArr;
  var nz := noise;
  result.push(Arr([JArrayCtor.from(nz.slice(0, 2000)), JArrayCtor.from(nz.slice(ArrLen(nz) - 2000)), SIZES, CHOP, band(0), band(1), band(2)]));
  var oc := TOcean.Create;
  for var i := 0 to ArrLen(steps) - 1 do
  begin
    var st := steps[i];
    oc.update(JNum(st.dt), JNum(st.time), JNum(st.wind), JNum(st.from), JNum(st.sinlat), TVec(st.cam), TVec(st.east), TVec(st.north), TVec(st.off));
    var hts := NewArr;
    for var j := 0 to ArrLen(probes) - 1 do hts.push(oc.height(TVec(probes[j])));
    var en := NewArr;
    for var j := 0 to ArrLen(ks) - 1 do en.push(Arr([oc.spec.energy(JNum(ks[j][0]), JNum(ks[j][1]), JNum(ks[j][2])), oc.spec.omni(JNum(ks[j][2]))]));
    result.push(JClone(Arr([oc.wind, oc.dir, oc.sdir, oc.t, oc.hs, oc.lost, oc.ripple, oc.lostFor, hts, en, oc.whitecaps, oc.spec.wp, oc.spec.alpha, oc.spec.salpha, oc.spec.tail])));
    if i = 0 then result.push(JArrayCtor.from(oc.cpuField));
  end;
end;
function t_ifft(re, im: Variant): Variant;
begin
  ifft(re, im);
  result := Arr([JArrayCtor.from(re), JArrayCtor.from(im)]);
end;
// tools/cmp_tilebuild.mjs
function t_tileElev(o: Variant): Variant;
begin
  result := NewArr;
  var id := TTileId.Create(Integer(o.id[0]), Integer(o.id[1]), Integer(o.id[2]));
  var raw := decodeRaw(o.rgba, Integer(o.n));
  result.push(JArrayCtor.from(raw));
  var h := F32(raw);
  var nearV := o.near;
  var nearFn: TNearFn := nil;
  if Truthy(nearV) then nearFn := lambda (dx, dy: Integer): Variant => CallFn(nearV, dx, dy);
  var t := cleanElev(id, h, Integer(o.n), nearFn, o.vt);
  result.push(JArrayCtor.from(t.h));
  var smp := NewArr;
  for var i := 0 to ArrLen(o.uv) - 1 do smp.push(t.sample(JNum(o.uv[i][0]), JNum(o.uv[i][1])));
  result.push(smp);
  var h2 := F32(raw);
  result.push(Arr([despike(h2, Integer(o.n), JNum(o.mpp), true), JArrayCtor.from(h2), spikePad(Integer(o.n), JNum(o.mpp))]));
end;
function t_tileMask(vt: Variant; ox, oy, sc, tileM: Float; useElev: Boolean; uvs: Variant): Variant;
begin
  var ea: TElevAt := nil;
  if useElev then ea := lambda (u, v: Float): Float => 30 * Sin(u * 9) + 20 * Cos(v * 7) - 10;
  var m := buildMask(vt, ox, oy, sc, tileM, ea);
  var mips := mipChain(m, MASK);
  var ms := NewArr;
  for var i := 0 to ArrLen(uvs) - 1 do
    ms.push(Arr([maskAt(mips, Integer(uvs[i][2]), JNum(uvs[i][0]), JNum(uvs[i][1]), Integer(uvs[i][3])), seaState(JNum(uvs[i][0]) * 4, JNum(uvs[i][1]) * 2 - 1, JNum(uvs[i][0]))]));
  var ml := NewArr;
  for var i := 0 to ArrLen(mips) - 1 do ml.push(JArrayCtor.from(mips[i]));
  result := Arr([ml, ms]);
end;
function t_tileMesh(ids, elev, runways, useMask: Variant; patches: Variant): Variant;
begin
  result := NewArr;
  var ev := elev;
  var ef: TElevFor := function (id: TTileId): TElevTile
    begin
      var h := ev[id.key];
      if Truthy(h) then result := TElevTile.Create(h, Integer(ev.n)) else result := nil;
    end;
  var mips: Variant := JNull;
  if Truthy(useMask) then mips := mipChain(useMask, MASK);
  for var i := 0 to ArrLen(ids) - 1 do
  begin
    var id := TTileId.Create(Integer(ids[i][0]), Integer(ids[i][1]), Integer(ids[i][2]));
    var r := buildTileMesh(id, ef, runways, mips, patches);
    result.push(Arr([r.center, r.radius, JArrayCtor.from(r.verts), JArrayCtor.from(r.heights), JArrayCtor.from(r.water), JArrayCtor.from(r.sea)]));
  end;
  result.push(JArrayCtor.from(tileIndices));
end;
function t_levelRunways(rw: Variant; pts: Variant): Variant;
begin
  result := NewArr;
  for var i := 0 to ArrLen(pts) - 1 do result.push(levelRunways(rw, JNum(pts[i][0]), JNum(pts[i][1]), JNum(pts[i][2])));
end;
// tools/cmp_wgsl.mjs
function t_wgsl: Variant;
begin
  result := NewObj;
  result.PIT18 := PIT18;
  result.COMMON := COMMON; result.TRANS_LUT := TRANS_LUT; result.SKY_LUT := SKY_LUT; result.SKY := SKY;
  result.TERRAIN := TERRAIN; result.PLANE := PLANE; result.POST := POST;
  result.NOISE := NOISE_WGSL; result.AMB := AMB; result.SHADOW := SHADOW; result.MARCH := MARCH;
  result.TEMPORAL := TEMPORAL; result.COMPOSITE := COMPOSITE;
  // detail/shaders.js
  result.BUILDINGS := BUILDINGS_WGSL; result.TREE_CULL := TREE_CULL_WGSL; result.TREE_FINISH := TREE_FINISH_WGSL;
  result.TREES := TREES_WGSL; result.ROADS := ROADS_WGSL; result.CARS := CARS_WGSL;
  result.FALLING := fallingTrees(TREES_WGSL);
  // render/deck350.js, canopy/*_wgsl.js
  result.DECK350 := DECK350; result.CANOPY_GLASS := CANOPY_GLASS; result.WGSL_CONSTS := WGSL_CONSTS;
  result.DROPS_SIM := DROPS_SIM; result.DROPS_MAP := DROPS_MAP;
end;
// tools/cmp_oceangpu.mjs
function t_oceanGpu(device, frames, probes: Variant): Variant;
begin
  result := NewArr;
  var og := TOceanGpu.Create(device);
  for var i := 0 to ArrLen(frames) - 1 do
  begin
    var f := frames[i];
    if not IsUndef(f.wind) then og.setWind(JNum(f.wind), JNum(f.from));
    og.update(f);
    var g := F32(12 + 3 * 8 * 4);
    og.globals(g, 0);
    var hs := NewArr;
    for var j := 0 to ArrLen(probes) - 1 do hs.push(og.height(TVec(probes[j])));
    result.push(Arr([JArrayCtor.from(g), JArrayCtor.from(og.u), hs, og.off]));
  end;
end;
function t_oceanWgsl: Variant; begin result := Arr([OCEAN_FFT, OCEAN_MIP]); end;
// tools/cmp_renderer.mjs: the same scene on both sides (keep in step)
function t_renderer(canvas, device, tileData, frames: Variant): Variant;
begin
  result := NewArr;
  var r := TRenderer.Create(canvas, device);
  var tiles := NewArr;
  for var i := 0 to ArrLen(tileData) - 1 do tiles.push(r.uploadTile(tileData[i]));
  var co: TC172Opts;
  co.noAo := true;
  r.setPlaneModel(buildC172(co), interleave);
  r.setShadows(1024);
  r.livery := F32(Arr([0.8, 0.1, 0.1, 1, 0.9, 0.9, 0.9, 1]));
  r.planeKind := 0;
  for var i := 0 to ArrLen(frames) - 1 do
  begin
    var fs := frames[i];
    var f := ObjAssign(NewObj, fs);
    var ts := NewArr;
    for var k := 0 to ArrLen(fs.tiles) - 1 do ts.push(O(['gpu', tiles[fs.tiles[k].idx], 'rel', fs.tiles[k].rel]));
    f.tiles := ts;
    if Truthy(fs.snow) then r.setSnowMap(fs.snow.px, TVec(fs.snow.c), JNum(fs.snow.w));
    if Truthy(fs.shadows) then r.setShadows(Integer(fs.shadows));
    if Truthy(fs.destroy) then r.destroyTile(tiles[fs.destroy]);
    if not IsUndef(fs.kind) then r.planeKind := fs.kind;
    if not IsUndef(fs.bloomOn) then r.bloomOn := fs.bloomOn;
    if Truthy(fs.paint) then r.setPaint(r.noPaintView);
    r.render(f);
    result.push(JClone(Arr([r.size, r.shadowsOn, r.plane.debris, r.plane.torn, r.aspect])));
  end;
end;
// tools/cmp_terrain.mjs
function t_nightMask(url, fetchFn, tiles: Variant): Variant;
begin
  var nl := TNightLights.Create(JStr(url), fetchFn);
  var ps := NewArr;
  for var i := 0 to ArrLen(tiles) - 1 do
  begin
    var t := tiles[i];
    var id := TTileId.Create(Integer(t[0]), Integer(t[1]), Integer(t[2]));
    var mk: Variant := JNull;
    if ArrLen(t) > 3 then mk := t[3];
    ps.push(nl.tileMask(id, mk, 256).then(lambda (m: Variant): Variant => Arr([JArrayCtor.from(m), JArrayCtor.from(mipChain1(m, 256)[3])])));
  end;
  result := PromiseAll(ps);
end;
procedure t_terrainWorker; begin TerrainWorkerMain; end;
function t_worldMake(canvas, device, opts: Variant): Variant;
begin
  var r := TRenderer.Create(canvas, device);
  var w := TWorld.Create(r, opts);
  var upd := function (cam, vp: Variant): Variant
    begin
      var d := w.update(TVec(cam), vp);
      result := NewArr;
      for var i := 0 to ArrLen(d) - 1 do result.push(d[i].rel);
    end;
  var gr := lambda (lat, lon: Float): Variant => w.ground(lat, lon);
  var gn := lambda (lat, lon: Float): Variant => w.groundNormal(lat, lon);
  var gz := lambda (lat, lon: Float): Variant => w.groundZoom(lat, lon);
  var ld := lambda: Variant => w.loading;
  var sr := procedure (rws: Variant) begin w.setRunways(rws); end;
  var ap := procedure (p: Variant) begin w.addPatch(p); end;
  var dp := procedure (k: Variant) begin w.dropPatch(k); end;
  var ea := lambda (pts: Variant): Variant => w.elevAt(pts);
  var ak := lambda (m: Variant): Variant => w.ask(m);
  var tz := lambda: Variant => JNum(w.tiles.size);
  result := NewObj;
  asm
    (@result).update = @upd; (@result).ground = @gr; (@result).groundNormal = @gn; (@result).groundZoom = @gz;
    (@result).loading = @ld; (@result).setRunways = @sr; (@result).addPatch = @ap; (@result).dropPatch = @dp;
    (@result).elevAt = @ea; (@result).ask = @ak; (@result).tileCount = @tz;
  end;
end;
// tools/cmp_layers.mjs: particle, rubble and bird layers on one renderer
function t_layersMake(canvas, device, o: Variant): Variant;
begin
  var r := TRenderer.Create(canvas, device);
  var pt := TParticles.Create(4000);
  var rb := TRubble.Create(1);
  var bd := TBirds.Create(ToI32(o.seed));
  for var i := 0 to ArrLen(o.forced) - 1 do bd.forced.push(o.forced[i]);
  var pl := TParticleLayer.Create(r, pt);
  var rl := TRubbleLayer.Create(r, rb);
  var bl := TBirdLayer.Create(r, bd);
  var al := TAoLayer.Create(r);
  var plane := NewObj;
  plane.pos := TVec(o.pos).Copy(0, 3);
  plane.vel := o.vel;
  plane.rot := o.rot;
  plane.flying := true;
  plane.shape := TBirdShape.&of(specByName(JStr(o.spec)));
  var stp := procedure (dt: Float)
    begin
      bd.step(dt, TVec(plane.pos), JStr(o.level), plane, o.env);
      plane.pos := add(TVec(plane.pos), scale(TVec(plane.vel), dt));
    end;
  var frm := function (f, pass, parts, chunks, enc, targets: Variant): Variant
    begin
      pt.list := parts;
      rb.chunks := chunks;
      f.cam := plane.pos;
      for var ly in [TRenderLayer(pl), TRenderLayer(rl), TRenderLayer(bl)] do
      begin
        ly.prepare(f);
        ly.drawOpaque(pass, f);
        ly.drawShadow(pass, 0, f);
        ly.drawShadow(pass, 1, f);
        ly.drawShadow(pass, 2, f);
        ly.drawTransparent(pass, f);
      end;
      al.post(enc, f, targets);
      result := Arr([pl.n, rl.n, bl.stats, bl.runs]);
    end;
  var rdy := lambda: Variant => bl.ready;
  result := NewObj;
  asm (@result).step = @stp; (@result).frame = @frm; (@result).ready = @rdy; end;
end;
// tools/cmp_layers.mjs: the precip layer in a scripted storm
function t_precipRun(canvas, device, op, targets: Variant): Variant;
begin
  var r := TRenderer.Create(canvas, device);
  var w := TWeather.Create(JNum(op.clouds));
  w.doy := JNum(op.doy);
  w.groundAt := op.groundAt;
  if Truthy(op.preset) then w.preset(JStr(op.preset));
  var cam0 := llaToPos(op.lat, op.lon, op.alt);
  if Truthy(op.field) then w.stormField(cam0, JNum(op.field));
  if Truthy(op.deckPlace) then w.deckPlace := op.deckPlace;
  if Truthy(op.snowMode) then w.snowMode := JStr(op.snowMode);
  if not IsUndef(op.freezing) then w.freezing := op.freezing;
  var agl := JNum(op.agl);
  var pl := TPrecipLayer.Create(r, w, lambda: Float => agl);
  var enc := device.createCommandEncoder();
  result := NewArr;
  for var k := 0 to Round(JNum(op.steps)) - 1 do
  begin
    var fr := k / JNum(op.steps);
    var cam := llaToPos(JNum(op.lat) + fr * JNum(op.dLat), JNum(op.lon) + fr * JNum(op.dLon), JNum(op.alt) + fr * JNum(op.dAlt));
    if JNum(op.strikeAt) = k then
    begin
      w.strike('ground', 4, 30, 0.1);
      w.strike('cloud', 6, 200, 0.3);
    end;
    w.advance(JNum(op.dt), cam, TVec(op.sun));
    var f := O(['time', w.time, 'cam', cam, 'sun', op.sun]);
    pl.prepare(f);
    pl.post(enc, f, targets[k mod 2]);
    if k mod Round(JNum(op.every)) = 0 then result.push(Arr([k, pl.rainNow, pl.snowNow, pl.nSegs, pl.flashes, pl.drops, JArrayCtor.from(pl.u)]));
  end;
end;
// tools/cmp_airfield.mjs: the airfield layer on a world with mock workers
function t_airfieldMake(canvas, device, opts: Variant): Variant;
begin
  var r := TRenderer.Create(canvas, device);
  var w := TWorld.Create(r, opts);
  var al := TAirfieldLayer.Create(r, w);
  var frm := function (f, pass: Variant): Variant
    begin
      al.prepare(f);
      al.drawOpaque(pass, f);
      al.drawShadow(pass, 0, f);
      al.drawShadow(pass, 1, f);
      al.drawShadow(pass, 2, f);
      al.drawTransparent(pass, f);
      result := Arr([al.stats, al.pending, JNum(al.fields.size)]);
    end;
  var st := procedure (dt: Float; player: Variant; wf, wk: Float) begin al.setTraffic(dt, player, wf, wk); end;
  var ol := procedure (c, l: Variant) begin al.setOwnLights(c, l); end;
  var sh := procedure (k: String; v: Boolean)
    begin
      if k = 'pave' then al.showPave := v else if k = 'props' then al.showProps := v else if k = 'lights' then al.showLights := v else al.showTraffic := v;
    end;
  var am := function (m: Variant): Variant begin result := al.addModels(m); end;
  var gfill := procedure (fn: Variant)
    begin
      al.groundFill := function (const cam: TVec; outp: Variant): Variant
        begin
          result := CallFn(fn, Arr([cam[0], cam[1], cam[2]]), outp);
        end;
    end;
  var wk := function (pos, reach: Variant): Variant begin result := al.wakeSources(TVec(pos), JNum(reach), NewArr); end;
  var gt := function (door, left: Variant): Variant begin result := al.gateNear(TVec(door), TVec(left)); end;
  result := NewObj;
  asm (@result).frame = @frm; (@result).setTraffic = @st; (@result).setOwnLights = @ol; (@result).show = @sh;
    (@result).addModels = @am; (@result).groundFill = @gfill; (@result).wake = @wk; (@result).gate = @gt; end;
end;
// tools/cmp_layers.mjs: the cloud layer over a scripted weather
function t_cloudsRun(canvas, device, op, targets: Variant): Variant;
begin
  var r := TRenderer.Create(canvas, device);
  var w := TWeather.Create(JNum(op.clouds));
  w.doy := JNum(op.doy);
  w.groundAt := op.groundAt;
  if Truthy(op.preset) then w.preset(JStr(op.preset));
  var cam0 := llaToPos(op.lat, op.lon, op.alt);
  if Truthy(op.field) then w.stormField(cam0, JNum(op.field));
  var cl := TCloudLayer.Create(r, w, op.opts);
  var enc := device.createCommandEncoder();
  result := NewArr;
  for var k := 0 to Round(JNum(op.steps)) - 1 do
  begin
    var fr := k / JNum(op.steps);
    var cam := llaToPos(JNum(op.lat) + fr * JNum(op.dLat), JNum(op.lon) + fr * JNum(op.dLon), JNum(op.alt) + fr * JNum(op.dAlt));
    if JNum(op.strikeAt) = k then w.strike('cloud', 6, 200, 0.3);
    if JNum(op.jumpAt) = k then cam := llaToPos(JNum(op.lat) + 0.05, JNum(op.lon), JNum(op.alt));
    if JNum(op.offAt) = k then cl.enabled := false;
    if JNum(op.glowAt) = k then
    begin
      var gp := llaToPos(JNum(op.lat), JNum(op.lon), 0);
      var gc: Variant;
      asm @gc = @gp; end;
      cl.setGlow(op.glowPx, gc);
      cl.glowGround := 120;
    end;
    if JNum(op.glowOffAt) = k then cl.setGlow(JNull, JNull);
    if JNum(op.onAt) = k then cl.enabled := true;
    w.advance(JNum(op.dt), cam, TVec(op.sun));
    var vp := NewArr;
    for var i := 0 to 15 do vp.push(Integer(i mod 5 = 0) + k * 0.001 * i);
    var f := O(['time', w.time, 'cam', cam, 'sun', op.sun, 'viewProj', vp]);
    cl.prepare(f);
    cl.post(enc, f, targets[k mod 2]);
    if k mod Round(JNum(op.every)) = 0 then result.push(Arr([k, cl.active, cl.frame, cl.histOk, cl.flip, JArrayCtor.from(cl.u)]));
  end;
end;
// tools/cmp_ui.mjs
procedure t_uiDrawSky(cv, w: Variant; hour: Float); begin drawSky(cv, w, hour); end;
procedure t_uiDrawWxIcon(cv, w: Variant; hour: Float); begin drawWxIcon(cv, w, hour); end;
function t_uiSkyWords(w: Variant): String; begin result := skyWords(w); end;
function t_uiHhmm(h: Float): String; begin result := hhmm(h); end;
procedure t_uiIcons(root: Variant); begin icons(root); end;
function t_uiShowPane(n: String): String; begin result := showPane(n); end;
// tools/cmp_tutorial.mjs: a lesson run against samples, the panel rendered each tick
function t_tutRun(li: Integer; samples: Variant; dt: Float; hasNext: Boolean; opts: Variant): Variant;
begin
  var r := TTutorialRunner.Create(LESSONS[li]);
  var pn := TTutorialPanel.Create(opts);
  pn.show(true);
  result := NewArr;
  for var k := 0 to ArrLen(samples) - 1 do
  begin
    if k = 17 then r.skip;
    r.update(dt, samples[k]);
    pn.render(r, hasNext);
    var fv: Variant := JNull;
    if r.failed <> '' then fv := r.failed;
    result.push(Arr([k, r.i, r.held, JClone(r.st), r.started, r.done, fv, r.flash, r.text, r.progress]));
  end;
  pn.show(false);
end;
function t_tutDone(const id: String): Variant; begin markDone(id); result := lessonsDone; end;
// tools/cmp_worldmap.mjs
function t_wmMake(canvas, opts: Variant): Variant;
begin
  var m := TWorldMap.Create(canvas, opts);
  var sa := procedure (a: Variant) begin m.setAirports(a); end;
  var se := procedure (a: Variant; fly: Boolean) begin m.select(a, fly); end;
  var sp := procedure (p: Variant) begin m.setPoint(p); end;
  var sr := procedure (p: Variant; fit: Boolean) begin m.setRoute(p, fit); end;
  var fl := procedure (la, lo, zz, ms: Float) begin m.flyTo(la, lo, zz, ms); end;
  var st := lambda: Variant => Arr([m.cx, m.cy, m.z, m.dirty, m.sel, m.point, m.hover, Truthy(m.anim), JNum(m.img.map.size), JNum(m.lab.map.size)]);
  var lb := procedure (v: Boolean) begin m.labels := v; end;
  result := NewObj;
  asm (@result).setAirports = @sa; (@result).select = @se; (@result).setPoint = @sp; (@result).setRoute = @sr; (@result).flyTo = @fl; (@result).state = @st; (@result).setLabels = @lb; end;
end;
function t_wmMerc(la, lo: Float): Variant; begin var m := toMerc(la, lo); result := Arr([m[0], m[1], fromMerc(m[0], m[1])[0], fromMerc(m[0], m[1])[1]]); end;
// tools/cmp_minimap.mjs
function t_mmMake(parent: Variant): Variant;
begin
  var m := TMinimap.Create(parent);
  var up := procedure (dt: Float; st: Variant) begin m.update(dt, st); end;
  var tg := procedure begin m.toggle; end;
  var fl := procedure (v: Boolean) begin m.setFlying(v); end;
  var stt := lambda: Variant => Arr([m.visible, m.level, m.size, m.headingUp, m.flying, m.since, m.dirty, m.pos[0], m.pos[1], m.dpr, JNum(m.img.map.size)]);
  result := NewObj;
  asm (@result).update = @up; (@result).toggle = @tg; (@result).setFlying = @fl; (@result).state = @stt; end;
end;
function t_mmPure(a: Variant): Variant;
begin
  result := NewArr;
  for var i := 0 to ArrLen(a) - 1 do
  begin
    var q := a[i];
    var pr := project(q[0], q[1], q[2], q[3], q[4], q[5]);
    result.push(Arr([metersPerPx(q[0], q[4]), scaleBar(q[6], q[7], false), scaleBar(q[6], q[7], true), pr[0], pr[1], distanceM(q[0], q[1], q[8], q[9])]));
  end;
end;
// tools/cmp_touch.mjs
function t_touchMake(target: Variant): Variant;
begin
  var inp := TUserInput.Create(target);
  var tc := TTouchControls.Create(inp);
  var fr := procedure (f: Boolean; th: Float) begin tc.frame(f, th); end;
  var stl := lambda (v, a: Boolean): Variant => tc.setTilt(v, a);
  var stt := lambda: Variant => Arr([JClone(tc.state), tc.seen, tc.visible, tc.lever, tc.leverHeld, tc.stickHeld, JClone(tc.tilt), JClone(inp.pressed), SameValue(inp.touch, tc.state)]);
  result := NewObj;
  asm (@result).frame = @fr; (@result).setTilt = @stl; (@result).state = @stt; end;
end;
// tools/cmp_weather_ui.mjs
function t_wxUiMake(el, opts: Variant): Variant;
begin
  var w := TWeather.Create(0.4);
  var ui := buildWeatherUI(el, w, opts);
  var stt := lambda: Variant => Arr([w.clouds, w.cloudBase, w.cloudDepth, w.storms, w.alto, w.haze, w.windSpeed, w.windFrom, w.gusts, w.rainSet, w.snowMode, w.live,
    w.placed.Length, w.summary, w.presetName]);
  var ch := procedure begin w.preset('storms'); w.changed; end;
  result := NewObj;
  asm (@result).state = @stt; (@result).ui = @ui; (@result).changeElsewhere = @ch; end;
end;
// tools/cmp_controls_ui.mjs
function t_ctlUiMake(el: Variant; withEl: Boolean): Variant;
begin
  var b := TBindings.Create;
  var saved := 0; var changed := 0;
  b.onSaved := procedure begin saved := saved + 1; end;
  b.onChange := procedure begin changed := changed + 1; end;
  var ui: Variant;
  if withEl then ui := setupControlsUi(el, b) else ui := setupControlsUi(JNull, b);
  var stt := lambda: Variant => Arr([JClone(b.capture), JClone(b.axes), JClone(b.keys), JClone(b.buttons), saved, changed]);
  var cap := procedure (k, id: String) begin b.startCapture(k, id); end;
  var poll := procedure (p: Variant) begin b.poll(p); end;
  var notify := procedure begin if Assigned(b.onChange) then b.onChange(); end;
  result := NewObj;
  asm (@result).ui = @ui; (@result).state = @stt; (@result).capture = @cap; (@result).poll = @poll; (@result).notify = @notify; end;
end;
// tools/cmp_career_ui.mjs
function t_crUiMake(store, nowFn, dollar, pilot, setPilot: Variant): Variant;
begin
  var c := TCareer.Create(store, nowFn);
  var cm := lambda (e: Variant): Variant => c.commit(e);
  var mi := lambda (id, t: String; r: Variant): Variant => c.mission(id, t, r);
  var mk := lambda: Variant => setupCareer(dollar, c, pilot, setPilot);
  var dd := lambda: Variant => JClone(c.d);
  result := NewObj;
  asm (@result).commit = @cm; (@result).mission = @mi; (@result).setup = @mk; (@result).data = @dd; end;
end;
// tools/cmp_hangar.mjs
function t_hangar(ctx: Variant): Variant; begin result := setupHangar(ctx); end;
function t_hangarTable: Variant; begin result := AIRCRAFT; end;
// tools/cmp_mission_ui.mjs
function t_missionUi(ctx: Variant): Variant; begin result := setupMissions(ctx); end;
// tools/cmp_audio.mjs: segments of {params, jump, events, n} rendered in blocks of 128
function t_synthRender(rate: Float; seed: Integer; segs: Variant): Variant;
begin
  var sy := TSynth.Create(rate, seed);
  sy.meter := F64(10);
  result := NewArr;
  for var i := 0 to ArrLen(segs) - 1 do
  begin
    var sg := segs[i];
    if Truthy(sg.jump) then sy.jump(sg.jump);
    if Truthy(sg.params) then sy.setParams(sg.params);
    if Truthy(sg.events) then for var j := 0 to ArrLen(sg.events) - 1 do sy.event(sg.events[j]);
    var n := Integer(sg.n);
    var L := F32(n); var R := F32(n);
    var off := 0;
    while off < n do
    begin
      var k := Min(128, n - off);
      sy.process(L, R, k, off);
      off := off + k;
    end;
    result.push(Arr([L, R]));
  end;
  result.push(sy.meter);
end;
// tools/cmp_audio.mjs: the listener over a scripted flight
function t_listenerRun(const specName: String; lat, lon, alt, hdg, speed: Float; steps, ground: Variant): Variant;
begin
  var pl := TPlane.spawn(specByName(specName), lat, lon, alt, hdg, speed);
  var c := TControls.Create;
  var li := TListener.Create;
  result := NewArr;
  for var i := 0 to ArrLen(steps) - 1 do
  begin
    var st := steps[i];
    if Truthy(st.respawn) then pl := TPlane.spawn(specByName(specName), lat, lon, alt, hdg, speed);
    pl.pos := TVec(st.pos); pl.vel := TVec(st.vel); pl.gLoad := JNum(st.gLoad); pl.alpha := JNum(st.alpha);
    pl.onGround := Truthy(st.onGround); pl.gear := JNum(st.gear); pl.flaps := JNum(st.flaps); pl.propRate := JNum(st.propRate);
    pl.n1 := JNum(st.n1); pl.burner := JNum(st.burner); pl.power := JNum(st.power); pl.throttle := JNum(st.throttle);
    pl.running := Truthy(st.running); pl.cranking := Truthy(st.cranking); pl.parkingBrake := Truthy(st.parkingBrake);
    pl.air.sigmaW := JNum(st.sigmaW);
    c.brake := Truthy(st.brake); c.brakeLeft := JNum(st.brakeLeft);
    var fr := TAudioFrame.Create;
    fr.plane := pl;
    if Truthy(st.cam) then fr.cam := TVec(st.cam);
    fr.cockpit := Truthy(st.cockpit); fr.paused := Truthy(st.paused); fr.menu := Truthy(st.menu);
    fr.agl := JNum(st.agl); fr.crash := st.crash; fr.controls := c;
    if Truthy(st.world) then fr.ground := ground;
    fr.scrape := JNum(Coalesce(st.scrape, 0)); fr.rain := JNum(st.rain); fr.hail := JNum(st.hail); fr.master := JNum(st.master);
    result.push(li.update(JNum(st.dt), fr));
  end;
end;
function bldCtx(z, x, y: Integer; ext: Float; elevH: Variant; elevN: Integer; atlas: Variant): TCtx;
begin
  var el: TElevTile := nil;
  if Truthy(elevH) then el := TElevTile.Create(elevH, elevN);
  result := TCtx.Create(TTileId.Create(z, x, y), ext, el, atlas);
end;

function t_buildBuildings(z, x, y: Integer; vt, elevH: Variant; elevN: Integer; atlas: Variant): Variant;
begin
  var cx := bldCtx(z, x, y, JNum(vt.extent), elevH, elevN, atlas);
  var hoods := neighbourhoods(cx, vt);
  var hs := NewArr;
  for var h in hoods.c do hs.push(O(['cover', h.cover, 'green', h.green, 'wealth', h.wealth, 'meanH', h.meanH]));
  var r := buildBuildings(cx, vt, hoods);
  var m := r.mesh;
  var idx := NewArr;
  for var l in m.idx do idx.push(l);
  result := O(['hoods', hs, 'n', m.n, 'verts', m.f.slice(0, m.n * BV), 'idx', idx, 'radius', m.radius,
    'footprints', r.footprints, 'built', r.built, 'region', cx.region, 'center', cx.center]);
end;

function t_relate(unitM: Float; bs: Variant): Variant;
begin
  result := NewArr;
  for var rl in relate(unitM, bs) do
    result.push(O(['keep', rl.keep, 'lo', rl.lo, 'hi', rl.hi, 'root', rl.root, 'multi', rl.multi, 'top', rl.top, 'capped', rl.capped, 'above', rl.above]));
end;

function t_simplifyRing(ring: Variant; tol: Float): Variant;
begin
  var r := simplifyRing(ringOf(ring), tol);
  asm @result = @r; end;
end;

function t_treeMeshes: Variant; begin result := buildTreeMeshes; end;
function t_speciesWeights(lat, lon, elev: Float; urban, arid, scrub: Boolean): Variant;
begin
  var w := speciesWeights(lat, lon, elev, urban, arid, scrub);
  asm @result = @w; end;
end;
function t_placeTrees(z, x, y: Integer; vt, elevH: Variant; elevN: Integer; atlas, built: Variant; density: Float): Variant;
begin
  var cx := bldCtx(z, x, y, JNum(vt.extent), elevH, elevN, atlas);
  var hoods := neighbourhoods(cx, vt);
  result := placeTrees(cx, vt, hoods, built, density);
  result.block := blockMask(cx, vt);
end;
function t_unpackTree(k: Float): Variant; begin result := unpackTree(k); end;
function t_packTree(v: Integer; s, y: Float; tint: Variant): Float; begin result := packTree(v, s, y, TFloatArray(tint)); end;

function t_buildDetail(z, x, y: Integer; vt, elevH: Variant; elevN: Integer; atlas, opts: Variant): Variant;
begin
  var el: TElevTile := nil;
  if Truthy(elevH) then el := TElevTile.Create(elevH, elevN);
  result := buildDetail(TTileId.Create(z, x, y), vt, el, atlas, opts);
end;
function t_junctions(vt: Variant; urban: Boolean; um: Float): Variant;
begin
  result := NewArr;
  for var l in junctions(vt, urban, um) do
  begin
    var a := NewArr;
    for var ja in l do a.push([Variant(ja.p), O(['legs', ja.j.legs, 'best', ja.j.best, 'worst', ja.j.worst, 'half', ja.j.half])]);
    result.push(a);
  end;
end;
function t_redundant(vt: Variant; urban: Boolean; um: Float): Variant;
begin
  var r := redundant(vt, urban, um);
  asm @result = @r; end;
end;
function t_offPavement(vt: Variant; um: Float; rwys: Variant): Variant; begin result := offPavement(vt, um, rwys); end;
function t_carModels: Variant; begin result := buildCarModels; end;
function t_carsRun(net: Variant; tileSeed, steps: Integer; dt: Float; up: Variant): Variant;
begin
  linkNet(net);
  var cars := spawn(net, tileSeed, 520);
  var u: TVec;
  asm @u = @up; end;
  result := NewArr;
  for var k := 0 to steps - 1 do
  begin
    var ex := step(net, cars, dt, u, k);
    var poses := NewArr;
    for var i := 0 to ArrLen(cars) - 1 do
    begin
      var c: TCar;
      asm @c = (@cars)[@i]; end;
      poses.push(carPose(net, c, u));
    end;
    var cs := cars;
    asm (@result).push({ exits: @ex, cars: JSON.parse(JSON.stringify(@cs)), poses: @poses }); end;
  end;
end;
function t_carEnter(net, car: Variant; key: Float; up, was: Variant): Variant;
begin
  linkNet(net);
  var c: TCar; var u, w: TVec;
  asm @c = @car; @u = @up; @w = @was; end;
  result := enter(net, c, key, u, w);
end;
function t_activity(h: Float): Float; begin result := activity(h); end;

// tools/cmp_detail_layer.mjs: the detail layer on mock workers and the mock GPU
function t_detailMake(canvas, device, opts: Variant): Variant;
begin
  var r := TRenderer.Create(canvas, device);
  var w := TWorld.Create(r, O(['workers', 1]));
  var dl := TDetailLayer.Create(r, w, opts);
  var rw: Variant;
  asm @rw = (id) => { const [la] = id.latLon(0.5, 0.5); return la > 0 ? [[50.0, 8.62, 50.0, 8.66, 45]] : []; }; end;
  dl.runwaysIn := rw;
  // (the layer reads a TFallTrees: one mirrors the harness's {list})
  var fallJs: Variant := JNull;
  var fallT := TFallTrees.Create(1);
  var frm := function (f, pass: Variant): Variant
    begin
      if Truthy(fallJs) then fallT.list := fallJs.list;
      dl.prepare(f);
      dl.drawOpaque(pass, f);
      dl.drawShadow(pass, 0, f);
      dl.drawShadow(pass, 1, f);
      dl.drawShadow(pass, 2, f);
      var sd := dl.slotsData;
      result := Arr([dl.stats, JNum(dl.tiles.size), dl.inFlight, ArrLen(dl.drawList), JArrayCtor.from(sd.slice(0, 64 * 3)), JArrayCtor.from(sd.slice(128 * 64, 131 * 64))]);
    end;
  var st := procedure (k: String; v: Variant)
    begin
      if k = 'falling' then
      begin
        fallJs := v;
        var fv: Variant;
        asm @fv = @fallT; end;
        dl.falling := fv;
      end
      else if k = 'hour' then dl.hour := JNum(v)
      else if k = 'treesOn' then dl.treesOn := Truthy(v)
      else if k = 'buildingsOn' then dl.buildingsOn := Truthy(v)
      else if k = 'roadsOn' then dl.roadsOn := Truthy(v)
      else if k = 'carsOn' then dl.carsOn := Truthy(v);
    end;
  var rb := procedure begin dl.rebuild; end;
  var bd := function (la, lo: Float): Variant begin result := dl.building(la, lo); end;
  var bn := function (p: Variant; rr: Float): Variant begin result := dl.buildingsNear(p, rr); end;
  var tn := function (p: Variant; rr: Float): Variant begin result := dl.treesNear(p, rr); end;
  var fp := function (t: Variant; i: Integer): Variant begin result := dl.footprint(t, i); end;
  var kd := procedure (t: Variant; i: Integer) begin dl.knockDown(t, i); end;
  var ft := procedure (t: Variant) begin dl.fellTree(t); end;
  result := NewObj;
  asm
    (@result).frame = @frm; (@result).set = @st; (@result).rebuild = @rb; (@result).building = @bd;
    (@result).buildingsNear = @bn; (@result).treesNear = @tn; (@result).footprint = @fp; (@result).knockDown = @kd; (@result).fellTree = @ft;
  end;
end;

// tools/cmp_fg.mjs
function t_fgXml(s: String): Variant; begin var r := parseXml(s); asm @result = @r || null; end; end;
function t_fgAllowed(u: Variant): Variant; begin result := fgAllowed(u); end;
function t_fgSkipped(p: String): Boolean; begin result := skipped(p); end;
function t_fgRelPath(f: String; i: Variant; d: String): Variant; begin result := relPath(f, i, d); end;
function t_fgFlatten(get: Variant; f, d: String): Variant; begin result := flatten(get, f, d); end;
function t_fgReadSet(get: Variant; id, d: String): Variant; begin result := readSet(get, id, d); end;
function t_fgReadFdm(get, st: Variant): Variant; begin result := readFdm(get, st); end;
function t_fgBaseType(st, fdm: Variant): Variant; begin result := baseType(st, fdm); end;
function t_fgFindAircraft(paths: Variant; fb: String): Variant; begin result := findAircraft(paths, fb); end;
function t_fgReadZipDir(b: Variant): Variant; begin result := readZipDir(b); end;
function t_fgReadZipEntry(b, e: Variant): Variant; begin result := readZipEntry(b, e); end;

// tools/cmp_fg2.mjs
function t_fgParseJsbsim(xml, dir: String; get: Variant): Variant; begin result := parseJsbsim(xml, dir, get); end;
function t_fgCoefficients(j, s: Variant): Variant;
begin
  var p := state(j, JNum(s[0]), JNum(s[1]), JNum(s[2]), JNum(s[3]), TVec(s[4]), JNum(s[5]), JNum(s[6]), JNum(s[7]), JNum(s[8]), JNum(s[9]));
  var c := coefficients(j, p);
  var ms := p.missing;
  asm @result = [@c, [...@ms]]; end;
end;
function t_fgEvalFunc(o: String; v: Variant): Variant;
begin
  var p := TProps.Create;
  p.setP('a', JNum(v[0]));
  p.setP('b', JNum(v[1]));
  p.setP('c', JNum(v[2]));
  p.setP('nanp', NaN);
  var r := evalFunc(parseFunc(parseXml(o)), p);
  var ms := p.missing;
  asm @result = [@r, [...@ms]]; end;
end;
function t_fgParseYasim(x: String): Variant; begin result := parseYasim(x); end;
function t_fgPolarOf(a: Variant): Variant; begin result := polarOf(a); end;
function t_fgYasimToJsbsim(a: Variant; n: String): Variant; begin result := yasimToJsbsim(a, n); end;
function t_fgDensity(h: Float): Float; begin result := density(h); end;
function t_fgLeastSquares(p: Variant): Variant; begin var r := leastSquares(p); asm @result = @r; end; end;
function t_fgThousands(v: Float): String; begin result := thousands(v); end;
function t_fgFitAircraft(get, st, opts: Variant): Variant; begin result := fitAircraft(get, st, opts); end;

// tools/cmp_fgmodel.mjs
function canonDrive(d: TDrive): Variant;
begin
  if d = nil then exit(JNull);
  result := O(['input', Variant(d.input), 'gain', d.gain, 'curve', Variant(d.curve), 'offset', d.offset_]);
end;
function canonAnim(a: TAnim): Variant;
begin
  var tr := NewArr;
  for var d in a.turn do tr.push(canonDrive(d));
  var dv: Variant := JNull;
  if a.dir.Length > 0 then dv := Variant(a.dir);
  result := O(['kind', a.kind, 'turn', tr, 'slide', canonDrive(a.slide), 'dir', dv]);
end;
function t_fgReadSgi(d: Variant): Variant; begin result := readSgi(d); end;
function t_fgParseAc(t: String): Variant; begin result := parseAc(t); end;
function t_fgInputOf(p: String; fgm: Variant): Variant; begin result := inputOf(p, fgm); end;
function t_fgCondition(x: String): Variant; begin result := condition(parseXml(x)); end;
function t_fgBuildModel(fgm, files: Variant): Variant;
begin
  result := buildFgModel(fgm, files).then(function (r: Variant): Variant
    begin
      var m: TModel;
      asm @m = (@r).model; end;
      var ps := NewArr;
      for var p in m.pieces do
      begin
        var pv: Variant;
        asm @pv = @p; end;
        var me := p.mesh;
        var par: Variant := pv.parent;
        if JNum(par) < 0 then par := JNull;
        ps.push(O(['name', p.name, 'group', p.group, 'parent', par, 'pivot', Variant(p.pivot), 'axis', Variant(p.axis), 'anim', canonAnim(p.anim), 'role', Variant(p.role),
          'vis', p.vis, 'glass', p.glass, 'occluder', p.occluder, 'nearEye', pv.nearEye, 'cut', p.cut,
          'mesh', O(['pos', JArrayCtor.from(Variant(me.pos)), 'nrm', JArrayCtor.from(Variant(me.nrm)), 'col', JArrayCtor.from(Variant(me.col)), 'uv', JArrayCtor.from(Variant(me.uv)),
            'mat', JArrayCtor.from(Variant(me.mat)), 'idx', JArrayCtor.from(Variant(me.idx))])]));
      end;
      var lamps := NewArr;
      for var l in m.lamps do lamps.push(O(['piece', l.piece, 'at', Variant(l.at), 'id', l.id]));
      var bd := m.bounds;
      result := O(['size', r.size, 'warn', r.warn, 'triangles', r.triangles, 'images', r.images, 'pieces', ps, 'bounds', Variant(bd), 'lamps', lamps]);
    end);
end;

function t_scorchBits(k: Integer; s: Float): Integer; begin result := scorchBits(k, s); end;
function t_resistance(h, v: Float): Float; begin result := resistance(h, v); end;
function t_ignitionChance(f, e, s: Float; t: Boolean): Float; begin result := ignitionChance(f, e, s, t); end;

procedure ExportForTests;
begin
  asm
    globalThis.__sw = {
      earcut: @t_earcut,
      liveryUniform: @t_liveryUniform,
      cssColour: @t_cssColour,
      packModels: @t_packModels,
      mvtVector: @t_mvtVector,
      buildBuildings: @t_buildBuildings,
      relate: @t_relate,
      fgReadSgi: @t_fgReadSgi,
      fgParseAc: @t_fgParseAc,
      fgInputOf: @t_fgInputOf,
      fgCondition: @t_fgCondition,
      fgBuildModel: @t_fgBuildModel,
      fgParseJsbsim: @t_fgParseJsbsim,
      fgCoefficients: @t_fgCoefficients,
      fgEvalFunc: @t_fgEvalFunc,
      fgParseYasim: @t_fgParseYasim,
      fgPolarOf: @t_fgPolarOf,
      fgYasimToJsbsim: @t_fgYasimToJsbsim,
      fgDensity: @t_fgDensity,
      fgLeastSquares: @t_fgLeastSquares,
      fgThousands: @t_fgThousands,
      fgFitAircraft: @t_fgFitAircraft,
      fgXml: @t_fgXml,
      fgAllowed: @t_fgAllowed,
      fgSkipped: @t_fgSkipped,
      fgRelPath: @t_fgRelPath,
      fgFlatten: @t_fgFlatten,
      fgReadSet: @t_fgReadSet,
      fgReadFdm: @t_fgReadFdm,
      fgBaseType: @t_fgBaseType,
      fgFindAircraft: @t_fgFindAircraft,
      fgReadZipDir: @t_fgReadZipDir,
      fgReadZipEntry: @t_fgReadZipEntry,
      detailMake: @t_detailMake,
      buildDetail: @t_buildDetail,
      junctions: @t_junctions,
      redundant: @t_redundant,
      offPavement: @t_offPavement,
      carModels: @t_carModels,
      carsRun: @t_carsRun,
      activity: @t_activity,
      carEnter: @t_carEnter,
      treeMeshes: @t_treeMeshes,
      speciesWeights: @t_speciesWeights,
      placeTrees: @t_placeTrees,
      unpackTree: @t_unpackTree,
      packTree: @t_packTree,
      simplifyRing: @t_simplifyRing,
      raster: @t_raster,
      parseColour: @t_parseColour,
      instruments: @t_instruments,
      buildC172: @t_buildC172,
      buildDr400: @t_buildDr400,
      buildHeli: @t_buildHeli,
      seesHeli: @t_seesHeli,
      heliSpec: @t_heliSpec,
      b747Exterior: @t_b747Exterior,
      buildB747: @t_buildB747,
      seesB747: @t_seesB747,
      liningWindow: @t_liningWindow,
      b747Window: @t_b747Window,
      seesDr400: @t_seesDr400,
      seesC172: @t_seesC172,
      c172Window: @t_c172Window,
      c172Spec: @t_c172Spec,
      dr400Spec: @t_dr400Spec,
      b747Spec: @t_b747Spec,
      buildFa18: @t_buildFa18,
      parseAirports: @t_parseAirports,
      afParseDb: @t_afParseDb,
      afBuildGeo: @t_afBuildGeo,
      afBuildGraph: @t_afBuildGraph,
      afGeoTiles: @t_afGeoTiles,
      afFns: @t_afFns,
      afGH: @t_afGH,
      afBuildField: @t_afBuildField,
      afMarkLayout: @t_afMarkLayout,
      trafficSim: @t_trafficSim,
      crashSim: @t_crashSim,
      destructSim: @t_destructSim,
      nightMask: @t_nightMask,
      terrainWorker: @t_terrainWorker,
      worldMake: @t_worldMake,
      layersMake: @t_layersMake,
      precipRun: @t_precipRun,
      cloudsRun: @t_cloudsRun,
      tutRun: @t_tutRun,
      wmMake: @t_wmMake,
      mmMake: @t_mmMake,
      touchMake: @t_touchMake,
      wxUiMake: @t_wxUiMake,
      ctlUiMake: @t_ctlUiMake,
      crUiMake: @t_crUiMake,
      hangar: @t_hangar,
      missionUi: @t_missionUi,
      synthRender: @t_synthRender,
      listenerRun: @t_listenerRun, hangarTable: @t_hangarTable, mmPure: @t_mmPure, wmMerc: @t_wmMerc, tutDone: @t_tutDone,
      uiDrawSky: @t_uiDrawSky, uiDrawWxIcon: @t_uiDrawWxIcon, uiSkyWords: @t_uiSkyWords, uiHhmm: @t_uiHhmm, uiIcons: @t_uiIcons, uiShowPane: @t_uiShowPane,
      airfieldMake: @t_airfieldMake,
      renderer: @t_renderer,
      oceanGpu: @t_oceanGpu,
      oceanWgsl: @t_oceanWgsl,
      wgsl: @t_wgsl,
      tileElev: @t_tileElev,
      tileMask: @t_tileMask,
      tileMesh: @t_tileMesh,
      levelRunways: @t_levelRunways,
      waterSnow: @t_waterSnow,
      ocean: @t_ocean,
      ifft: @t_ifft,
      spawnWorker: @t_spawnWorker,
      parseAdsb: @t_parseAdsb,
      liveSim: @t_liveSim,
      liveMisc: @t_liveMisc,
      placeOf: @t_placeOf,
      searchPlaces: @t_searchPlaces,
      placeName: @t_placeName,
      gridRead: @t_gridRead,
      snowMisc: @t_snowMisc,
      radarWorker: @t_radarWorker,
      snowWorker: @t_snowWorker,
      runwayIndex: @t_runwayIndex,
      metar: @t_metar,
      loadLive: @t_loadLive,
      radarAnalyse: @t_radarAnalyse,
      radarMisc: @t_radarMisc,
      proxy: @t_proxy,
      proxyFetch: @t_proxyFetch,
      input: @t_input,
      inputTables: @t_inputTables,
      bindings: @t_bindings,
      bindMisc: @t_bindMisc,
      cockpit: @t_cockpit,
      careerRecord: @t_careerRecord,
      careerOps: @t_careerOps,
      careerMisc: @t_careerMisc,
      missionNormalize: @t_missionNormalize,
      missionRun: @t_missionRun,
      missionMisc: @t_missionMisc,
      missionClock: @t_missionClock,
      sameRunway: @t_sameRunway,
      missionBuiltin: @t_missionBuiltin,
      missionStore: @t_missionStore,
      birdsSim: @t_birdsSim,
      birdWeights: @t_birdWeights,
      birdVSlot: @t_birdVSlot,
      birdThud: @t_birdThud,
      birdHit: @t_birdHit,
      scorchBits: @t_scorchBits,
      resistance: @t_resistance,
      shedsUpdate: @t_shedsUpdate,
      ignitionChance: @t_ignitionChance,
      atcSim: @t_atcSim,
      atcFns: @t_atcFns,
      pathOps: @t_pathOps,
      afLevelGeo: @t_afLevelGeo,
      afTerrainPatch: @t_afTerrainPatch,
      afApplyLevel: @t_afApplyLevel,
      afPatchTouches: @t_afPatchTouches,
      poseC172: @t_poseC172,
      poseVisible: @t_poseVisible,
      geoidN: @t_geoidN,
      toSeaLevel: @t_toSeaLevel,
      ellipsoidal: @t_ellipsoidal,
      fixEllipsoid: @t_fixEllipsoid,
      weatherSim: @t_weatherSim,
      weatherFns: @t_weatherFns,
      planeSim: @t_planeSim,
      damageScenario: @t_damageScenario,
      searchAirports: @t_searchAirports,
      runwayStarts: @t_runwayStarts,
      parseNavaids: @t_parseNavaids,
      setNavData: @t_setNavData,
      near: @t_near,
      navReading: @t_navReading,
      adfBearing: @t_adfBearing,
      freqText: @t_freqText,
      stationLabel: @t_stationLabel,
      bearing: @t_bearing,
      radioSteps: @t_radioSteps,
      fa18Spec: @t_fa18Spec,
      buildA350: @t_buildA350,
      seesA350: @t_seesA350,
      a350Spec: @t_a350Spec,
      seesFa18: @t_seesFa18,
      airframeContacts: @t_airframeContacts,
      flapFrac: @t_flapFrac,
    };
  end;
end;

end.
