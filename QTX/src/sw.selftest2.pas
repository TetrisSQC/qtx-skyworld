unit sw.selftest2;

// Test exports for the units ported after 2026-12-01 (NativeJS additions):
// added to globalThis.__sw next to sw.selftest's. tools/cmp_new.mjs compares
// them with the JS modules.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.weather, sw.plane, sw.autopilot, sw.checklist_ui, sw.ground_ui, sw.apbar_ui, sw.flights_ui, sw.season, sw.icing, sw.gust,
  sw.orographic, sw.wake, sw.turbines, sw.aircraft.fa18_model, sw.replay, sw.flightsave,
  sw.aircraft.spec, sw.aircraft.c172_spec, sw.aitraffic, sw.airports, sw.checklist, sw.ground, sw.skyglow, sw.terrain.nightlights, sw.pose, sw.airframe, sw.aircraft.liveries, sw.render.rainbow,
  sw.canopy.config, sw.canopy.physics, sw.canopy.rain_effect, sw.canopy.system, sw.render.renderer, sw.aircraft.c172_model;

procedure ExportForTests2;

implementation

function t_seasonAt(lat, doy: Float): Variant;
begin
  var r := seasonAt(lat, doy);
  result := NewArr;
  result.push(r[0]);
  result.push(r[1]);
end;

function envOf(e: Variant): TIceEnv;
begin
  result := new TIceEnv;
  result.oatC := e.oatC;
  result.wet := e.wet;
  result.humidity := e.humidity;
end;

// icing: iceEnv/oatAt/rate on a table, then an Ice through a list of steps
function t_icing(envs, steps: Variant): Variant;
begin
  result := NewObj;
  var ev := NewArr;
  for var i := 0 to ArrLen(envs) - 1 do
  begin
    var a := envs[i];
    var e: TIceEnv;
    if IsUndef(a[6]) then e := iceEnv(a[0], a[1], a[2], a[3], a[4], a[5])
    else e := iceEnv(a[0], a[1], a[2], a[3], a[4], a[5], a[6]);
    ev.push(Arr([e.oatC, e.wet, e.humidity, TIce.rate(e, a[0] / 50), oatAt(a[0], a[1])]));
  end;
  result.envs := ev;
  var ice := TIce.Create;
  var st := NewArr;
  for var i := 0 to ArrLen(steps) - 1 do
  begin
    var s := steps[i];
    if Truthy(s.reset) then ice.reset;
    ice.step(s.dt, envOf(s.env), s.heat, s.v, Truthy(s.piston), s.throttle, Truthy(s.airborne));
    st.push(Arr([ice.wingMm, ice.pitot, ice.carb, ice.screen, ice.frac, ice.stallLoss, ice.liftK, ice.dragAdd,
      ice.mass(16.2), ice.engineK(true), ice.engineK(false), ice.pitotBlocked, ice.any, ice.note]));
  end;
  result.steps := st;
end;

function vecOut(const v: TVec): Variant;
begin
  result := NewArr;
  for var x in v do result.push(x);
end;

// a gust field through a list of ops: ['set', sh, lh, sw, lw] | ['adv', dt, wind, sigma] | ['at', pos, up] | ['calm']
function t_gust(seed, chord: Float; ops: Variant): Variant;
begin
  var g := TGustField.Create(seed, chord);
  result := NewArr;
  for var i := 0 to ArrLen(ops) - 1 do
  begin
    var o := ops[i];
    var op := JStr(o[0]);
    if op = 'set' then g.setAir(o[1], o[2], o[3], o[4])
    else if op = 'adv' then g.advance(o[1], TVec(o[2]), o[3])
    else if op = 'at' then result.push(vecOut(g.at(TVec(o[1]), TVec(o[2]))))
    else if op = 'calm' then result.push(g.calm);
  end;
  result.push(vecOut(g.drift));
end;

function t_gustProbes(spec: Variant): Variant;
begin
  result := NewArr;
  for var p in gustProbes(spec) do result.push(vecOut(p));
end;

function weatherOf(o: Variant): TWeather;
begin
  result := TWeather.Create(JNum(o.clouds));
  result.windSpeed := o.windSpeed;
  result.windFrom := o.windFrom;
  result.sun := o.sun;
end;

// orography: the weather's settings, a ground function (lat, lon rad) and points [pos, agl, t]
function t_oro(wo, ground, pts: Variant): Variant;
begin
  var wx := weatherOf(wo);
  var orog := TOrography.Create;
  var gf: TOroGround := function(lat, lon: Float): Variant
    begin
      result := CallFn(ground, lat, lon);
    end;
  result := NewArr;
  for var i := 0 to ArrLen(pts) - 1 do
  begin
    var p := pts[i];
    var pos := TVec(p[0]);
    orog.update(wx, pos, p[2], gf);
    var r := orog.at(wx, pos, p[1]);
    var air := TAir.Create;
    air.sigmaW := 1;
    air.sigmaH := 1.5;
    air.lenW := 500;
    air.lenH := 800;
    air.draft := 0.2;
    applyOro(air, r);
    result.push(Arr([r.w, r.slope, r.wave, r.rotor, ArrLen(orog.heights), air.sigmaW, air.sigmaH, air.lenW, air.lenH, air.draft, wx.stability]));
  end;
end;

// wakes: steps of [dt, t, sources, player, probe]; wind = a constant vector, ground = a JS function of p
function t_wake(steps, wind, ground: Variant; fallback, sigma: Float): Variant;
begin
  var wk := TWakes.Create;
  wk.sigma := sigma;
  var wv := TVec(wind);
  var wf: TWakeWind := function(const p: TVec; agl: Float): TVec
    begin
      result := [wv[0], wv[1] * (1 + agl / 1000), wv[2]];
    end;
  var gf: TWakeGround := function(const p: TVec): Variant
    begin
      result := CallFn(ground, p);
    end;
  result := NewArr;
  for var i := 0 to ArrLen(steps) - 1 do
  begin
    var s := steps[i];
    wk.step(s[0], s[1], s[2], wf, gf, fallback, TVec(s[3]));
    var segs := wk.near(TVec(s[4]), 600, s[1]);
    var sv := NewArr;
    for var g in segs do sv.push(Arr([vecOut(g.a), vecOut(g.b), g.sepA, g.sepB, g.gamma, g.core]));
    var nn := 0;
    for var tr in wk.trails do nn := nn + tr.nodes.Length;
    var mids := NewArr;
    for var tr in wk.trails do for var nd in tr.nodes do mids.push(Arr([vecOut(nd.mid), nd.sep, nd.pend, nd.ground]));
    result.push(Arr([sv, vecOut(induced(segs, TVec(s[4]))), wk.trails.Length, nn, mids]));
  end;
end;

function t_typeMass: Variant;
begin
  result := vecOut(TYPE_MASS);
end;

function t_turbNear(raw, pts: Variant): Variant;
begin
  var pk := parsePack(raw);
  result := NewArr;
  result.push(pk.count);
  for var i := 0 to ArrLen(pts) - 1 do result.push(turbinesNear(pk, pts[i][0], pts[i][1], pts[i][2]));
end;

function t_turbOmega(rotor, v: Float): Float; begin result := omega(rotor, v); end;
function t_turbUnit(i: Float; k: Integer): Float; begin result := turbUnit(turbHash(i), k); end;

function drawOut(o: Variant): Variant;
begin
  asm @result = [[...(@o).byMesh.entries()].filter((e) => e[1].length).sort((a, b) => a[0] - b[0]), [...(@o).lights]]; end;
end;

// ops: ['step', dt, cam] | ['draw', cam, time, wind, night, base] | ['hit', a, b, r, wind] | ['off'] | ['on']
function t_turbSim(raw, ground, ops: Variant): Variant;
begin
  var tb := TTurbines.Create;
  tb.pack := parsePack(raw);
  var gf: TTurbGround := function(lat, lon: Float): Variant
    begin
      result := CallFn(ground, lat, lon);
    end;
  var outp := O(['byMesh', NewMap, 'lights', NewArr]);
  result := NewArr;
  for var i := 0 to ArrLen(ops) - 1 do
  begin
    var o := ops[i];
    var op := JStr(o[0]);
    if op = 'step' then
    begin
      tb.step(o[1], TVec(o[2]), gf);
      result.push(Arr([ArrLen(tb.nearList), tb.since]));
    end
    else if op = 'draw' then result.push(drawOut(tb.draw(TVec(o[1]), o[2], o[3], Truthy(o[4]), o[5], outp)))
    else if op = 'hit' then result.push(tb.hit(TVec(o[1]), TVec(o[2]), o[3], o[4]))
    else if op = 'off' then tb.enabled := false
    else if op = 'on' then tb.enabled := true;
  end;
end;

function t_turbModels(raw: Variant): Variant;
begin
  result := turbineModels(parseModel(raw, 'wind turbine'));
end;

function JClone(v: Variant): Variant;
begin
  asm @result = structuredClone(@v); end;
end;

function planeOut(p: TPlane): Variant;
begin
  result := Arr([vecOut(p.pos), vecOut(p.vel), vecOut(p.rot), vecOut(p.omega), vecOut(p.stick), p.throttle, p.flaps, p.gear,
    p.speedbrake, p.canopy, p.burner, p.n1, p.prop, p.propRate, p.onGround, p.gearDown, p.flapSet, p.fuel, p.payload,
    p.running, p.ignition, p.sys.elec.master, p.mixture, p.parkingBrake, p.landingLights]);
end;

// replay: fly a C172 with a recorder, then look back, cut and play
function t_replay(lat, lon: Float; ops: Variant): Variant;
begin
  var p := TPlane.spawn(C172, lat, lon, 1200, 0.5, 55);
  var rec := TRecorder.Create;
  var pb: TPlayback := nil;
  var c := TControls.Create;
  result := NewArr;
  for var i := 0 to ArrLen(ops) - 1 do
  begin
    var o := ops[i];
    var op := JStr(o[0]);
    if op = 'fly' then
    begin
      c.roll := o[2];
      c.pitch := o[3];
      for var k := 1 to Integer(o[1]) do
      begin
        p.step(RT(1) / 60, c, o[4]);
        rec.push(p.t, p);
      end;
      result.push(Arr([ArrLen(rec.buf), rec.span]));
    end
    else if op = 'jump' then p.pos := [p.pos[0] + 5000, p.pos[1], p.pos[2]]
    else if op = 'at' then result.push(rec.at(o[1]))
    else if op = 'cut' then
    begin
      rec.cut(o[1]);
      result.push(Arr([ArrLen(rec.buf), rec.span]));
    end
    else if op = 'play' then
    begin
      if pb = nil then pb := TPlayback.Create(rec, 'r');
      pb.speed := o[2];
      if Truthy(o[3]) then pb.paused := not pb.paused;
      pb.step(rec, o[1], p);
      result.push(Arr([pb.t, pb.paused, pb.resume, planeOut(p)]));
    end
    else if op = 'clear' then rec.clear;
  end;
end;

// flight saves on a mock store
function t_flightsave(store, ops: Variant): Variant;
begin
  var p := TPlane.spawn(C172, 0.83, 0.15, 900, 1.1, 50);
  var w := TWeather.Create(0.4);
  w.doy := 200;
  result := NewArr;
  for var i := 0 to ArrLen(ops) - 1 do
  begin
    var o := ops[i];
    var op := JStr(o[0]);
    if op = 'snap' then
    begin
      p.fuel := o[2];
      p.flapSet := o[3];
      p.parkingBrake := Truthy(o[4]);
      var s := snapshot(o[1], p, 'c172', 412.5, 13.25, w);
      s.unix := o[5];
      result.push(JClone(s));
      result.push(writeFlight(s, store));
    end
    else if op = 'list' then result.push(JClone(listFlights(store)))
    else if op = 'del' then deleteFlight(o[1], store)
    else if op = 'apply' then
    begin
      var q := TPlane.spawnGround(C172, 0.8, 0.1, 300, 0);
      var all := listFlights(store);
      applySaved(q, all[Integer(o[1])], Truthy(o[2]));
      result.push(planeOut(q));
    end;
  end;
end;

// AI traffic on the real airports: steps of [dt, lat, lon] (degrees), toggles with dt < 0
function t_aiTraffic(text, steps: Variant): Variant;
begin
  var apts := parseAirports(JStr(text));
  var ai := TAiTraffic.Create;
  result := NewArr;
  for var i := 0 to ArrLen(steps) - 1 do
  begin
    var s := steps[i];
    if Float(s[0]) < 0 then
    begin
      ai.on := not ai.on;
      continue;
    end;
    var rep := ai.step(s[0], [Float(s[1]), Float(s[2])], apts);
    result.push(Arr([rep, JClone(ai.flights), ai.rng, ai.tSpawn, ai.tReport]));
  end;
  result.push(Arr([nm([50.0, 8.5], [40.6, -73.8]), course([50.0, 8.5], [40.6, -73.8]), ahead(50, 8.5, 3000, 290), ahead(10, 179, 300, 90)]));
end;

function planeFrom(spec, s: Variant): TPlane;
begin
  var p := TPlane.Create(spec);
  p.parkingBrake := Truthy(s.parkingBrake); p.sys.elec.master := Truthy(s.master); p.ignition := Truthy(s.ignition);
  p.running := Truthy(s.running); p.mixture := s.mixture; p.fuelSelector := s.fuelSelector; p.throttle := s.throttle;
  p.flapSet := s.flapSet; p.gearDown := Truthy(s.gearDown); p.landingLights := Truthy(s.landingLights);
  p.canopyOpen := Truthy(s.canopyOpen); p.speedbrake := s.speedbrake; p.propeller := s.propeller; p.cowlFlaps := s.cowlFlaps;
  p.onGround := Truthy(s.onGround); p.vel := [Float(s.vel[0]), Float(s.vel[1]), Float(s.vel[2])]; p.reverser := s.reverser;
  p.carbHeat := Truthy(s.carbHeat); p.pitotHeat := Truthy(s.pitotHeat);
  result := p;
end;

// checklists: the data, listsFor, met over states, and the ticks
function t_checklist(specs, kits, states, iss, ops: Variant): Variant;
begin
  result := NewArr;
  result.push(FAMILIES);
  var lf := NewArr;
  for var i := 0 to ArrLen(specs) - 1 do
    for var k := 0 to ArrLen(kits) - 1 do
    begin
      var l := listsFor(specs[i], JStr(kits[k]));
      var nm_ := NewArr;
      for var j := 0 to ArrLen(l) - 1 do nm_.push(l[j].name);
      lf.push(nm_);
    end;
  result.push(lf);
  var mt := NewArr;
  for var si := 0 to ArrLen(states) - 1 do
  begin
    var p := planeFrom(specs[states[si].spec], states[si]);
    var row := NewArr;
    for var k := 0 to ArrLen(iss) - 1 do row.push(met(JStr(iss[k]), p, Truthy(states[si].ap)));
    mt.push(row);
  end;
  result.push(mt);
  var ck := TChecklists.Create;
  var p0 := planeFrom(specs[0], states[3]);
  for var i := 0 to ArrLen(ops) - 1 do
  begin
    var o := ops[i];
    var op := JStr(o[0]);
    if op = 'sync' then ck.sync(listsFor(specs[o[1]], JStr(o[2])))
    else if op = 'toggle' then ck.toggle(o[1], o[2])
    else if op = 'list' then ck.list := o[1];
    result.push(Arr([ck.list, JClone(ck.ticks), ck.state(p0, Truthy(o[3]))]));
  end;
end;

// ground services: a plane standing on the ground, ops [act, a] | [step, dt, n] | [draw]
function t_ground(spec, wld, gateFn, ops: Variant): Variant;
begin
  var p := TPlane.spawnGround(spec, 0.87, 0.15, 110, 0.7);
  var gs := TGroundServices.Create;
  var fg: TFindGate := function(const door, left: TVec): Variant
    begin
      result := CallFn(gateFn, vecOut(door), vecOut(left));
    end;
  var gh: TGroundH := function(lat, lon: Float): Variant
    begin
      result := wld.ground(lat, lon).h;
    end;
  var outp := O(['byMesh', NewMap, 'lights', NewArr]);
  var c := TControls.Create;
  result := NewArr;
  for var i := 0 to ArrLen(ops) - 1 do
  begin
    var o := ops[i];
    var op := JStr(o[0]);
    if op = 'act' then result.push(gs.act(JStr(o[1]), p, fg))
    else if op = 'step' then
    begin
      var msgs := NewArr;
      for var k := 1 to Integer(o[2]) do
      begin
        var st := gs.steer;
        if not IsNullish(st) then c.yaw := st else c.yaw := 0;
        c.brake := Truthy(o[3]);
        p.step(o[1], c, wld);
        var m := gs.step(o[1], p);
        if not IsNullish(m) then msgs.push(m);
      end;
      result.push(Arr([msgs, planeOut(p), p.tow, JClone(gs.push), gs.bridgeOn, gs.bridge, gs.gate, gs.fuelTo, gs.boardTo, gs.stairs, gs.baggage, gs.busy, gs.steer]));
    end
    else if op = 'brake' then p.parkingBrake := Truthy(o[1])
    else if op = 'draw' then
    begin
      gs.draw(p, [p.pos[0] + 30, p.pos[1] - 10, p.pos[2]], gh, outp);
      result.push(drawOut(outp));
    end;
  end;
  result.push(vecOut(TGroundServices.door(spec)));
end;

// sky glow: f16 on values, blur, and the grids + texels at points (a promise)
function t_skyglow(fetchFn, vals, pts: Variant): Variant;
begin
  var fv := NewArr;
  for var i := 0 to ArrLen(vals) - 1 do fv.push(f16(vals[i]));
  var src := F32(64 * 64);
  for var i := 0 to 64 * 64 - 1 do src[i] := (i * 37 mod 101) / 100;
  var bl := blur(src, 64, 2.5);
  var nl := TNightLights.Create('night.bin', fetchFn);
  var proms := NewArr;
  for var i := 0 to ArrLen(pts) - 1 do proms.push(nl.grid(pts[i][0], pts[i][1], pts[i][2], pts[i][3]));
  result := PromiseAll(proms).then(function (grids: Variant): Variant
    begin
      var tx := NewArr;
      tx.push(glowTexels(grids[0]));
      result := Arr([fv, bl, grids, tx]);
    end);
end;

// snapRunways on the airports named, a promise of their runway ends afterwards
function t_snapRunways(text, idents, fetchVec: Variant): Variant;
begin
  var apts := parseAirports(JStr(text));
  var chosen := NewArr;
  for var i := 0 to ArrLen(apts) - 1 do
    if Truthy(idents.includes(apts[i].ident)) then chosen.push(apts[i]);
  var proms := NewArr;
  for var i := 0 to ArrLen(chosen) - 1 do proms.push(snapRunways(chosen[i], fetchVec));
  result := PromiseAll(proms).then(function (x: Variant): Variant
    begin
      result := NewArr;
      for var i := 0 to ArrLen(chosen) - 1 do
      begin
        var a := chosen[i];
        var rs := NewArr;
        for var k := 0 to ArrLen(a.rwys) - 1 do rs.push(a.rwys[k].pos);
        result.push(Arr([a.ident, Truthy(a.snapped), rs]));
      end;
    end);
end;

function t_inputValue(ids, states: Variant): Variant;
begin
  result := NewArr;
  for var si := 0 to ArrLen(states) - 1 do
    for var i := 0 to ArrLen(ids) - 1 do
    begin
      var inp: TInput;
      if IsUndef(ids[i][1]) then inp := Input.mk(JStr(ids[i][0])) else inp := Input.mk(JStr(ids[i][0]), Integer(ids[i][1]));
      result.push(inputValue(inp, states[si]));
    end;
end;

function t_liveries(ids, acs: Variant): Variant;
begin
  result := NewArr;
  result.push(LIVERIES);
  for var a := 0 to ArrLen(acs) - 1 do
    for var i := 0 to ArrLen(ids) - 1 do
      result.push(Arr([liveryUniform(ids[i], acs[a]), liveryTitle(ids[i], acs[a]), liveryPaint(ids[i], acs[a])]));
end;

function t_rainbow(degs: Variant): Variant;
begin
  result := NewArr;
  result.push(rainbowLUT);
  for var i := 0 to ArrLen(degs) - 1 do result.push(vecOut(rainbowPhase(degs[i][0], degs[i][1])));
end;

function t_canopyPhys(cases, cfgs, store: Variant): Variant;
begin
  result := NewArr;
  result.push(FACES);
  result.push(CANOPY_QUALITY);
  for var i := 0 to ArrLen(cases) - 1 do
  begin
    var c := cases[i];
    var g := TVec(c.g); var air := TVec(c.air);
    result.push(Arr([capVolume(c.r), capRadius(c.vol), vecOut(dropForce(c.r, g, air)), vecOut(dropVelocity(c.r, g, air, c.pin)),
      faceForces(TVec(c.gb), TVec(c.acc), TVec(c.ab)), impactSpeed(FACES[i mod 3], TVec(c.ab), TVec(c.down)),
      spawnRate(c.rain, c.imp, c.dens), impactRadius(c.h, c.rain, c.speed)]));
  end;
  for var i := 0 to ArrLen(cfgs) - 1 do result.push(canopyRain(cfgs[i], 0.4));
  var rd: TCanopyRead := function (const key: String): Variant begin result := CallFn(store.read, key); end;
  var wr: TCanopyWrite := procedure (const key, value: String) begin CallFn(store.write, key, value); end;
  result.push(loadCanopyConfig(rd, false));
  result.push(loadCanopyConfig(rd, true));
  saveCanopyConfig(wr, O(['on', false, 'quality', 'medium', 'mode', 'manual', 'amount', 0.25]));
  result.push(loadCanopyConfig(rd, false));
end;

function envOfC(e: Variant): TCanopyEnv;
begin
  asm @result = @e; end;
end;

// the canopy system as a renderer layer over frames: ops in each frame {env, dt, cfg, reset, inside}
function t_canopySys(canvas, device, frames, cfg0: Variant): Variant;
begin
  result := NewArr;
  var r := TRenderer.Create(canvas, device);
  var co: TC172Opts;
  co.noAo := true;
  r.setPlaneModel(buildC172(co), interleave);
  r.planeKind := 0;
  var sys := TCanopyWeatherSystem.Create(device, cfg0);
  sys.attach(r);
  r.layers.Add(sys);
  for var i := 0 to ArrLen(frames) - 1 do
  begin
    var fs := frames[i];
    if Truthy(fs.cfg) then sys.setConfig(fs.cfg);
    if Truthy(fs.reset) then sys.reset;
    if Truthy(fs.env) then sys.update(fs.dt, envOfC(fs.env));
    r.render(fs);
    var uu := sys.u;
    var ua: Variant;
    asm @ua = Array.from(@uu); end;
    result.push(JClone(Arr([ua, vecOut(sys.planeVec(Truthy(fs.plane.inside))), sys.active, sys.dirty, sys.rainFx.rain, sys.rainFx.dry, vecOut(sys.rainFx.owed), sys.rainFx.wet, sys.seed])));
  end;
end;


// ---------------------------------------------------------------- the panels (tools/cmp_panels.mjs)

function apOut(ap: TAutopilot): Variant;
begin
  result := O(['on', ap.on, 'lat', ap.lat, 'vert', ap.vert, 'hdg', ap.hdg, 'alt', ap.alt, 'vs', ap.vs, 'at', ap.at, 'spd', ap.spd, 'navCap', ap.navCap, 'altCap', ap.altCap]);
end;

procedure apIn(ap: TAutopilot; o: Variant);
begin
  ap.on := Truthy(o.on); ap.lat := JStr(o.lat); ap.vert := JStr(o.vert); ap.hdg := o.hdg; ap.alt := o.alt; ap.vs := o.vs;
  ap.at := Truthy(o.at); ap.spd := o.spd; ap.navCap := Truthy(o.navCap); ap.altCap := Truthy(o.altCap);
end;

// the checklist panel: update(spec, state, apOn, kit) builds the plane and the lists here
function t_mkChecklistPanel(parent: Variant): Variant;
begin
  var cp := TChecklistPanel.Create(parent);
  var r := NewObj;
  r.el := cp.el;
  r.open := function: Boolean begin result := cp.open; end;
  r.toggle := procedure (v: Variant) begin if IsUndef(v) then cp.toggle else cp.toggle(Truthy(v)); end;
  r.reset := procedure (v: Variant) begin cp.reset; end;
  r.update := procedure (spec, st, apOn, kit: Variant)
    begin
      var p := planeFrom(spec, st);
      cp.update(p, Truthy(apOn), listsFor(spec, JStr(kit)));
    end;
  r.state := function (v: Variant): Variant begin result := Arr([cp.c.list, JClone(cp.c.ticks), cp.key]); end;
  result := r;
end;

// the ground panel: update(spec, state, g) with g a plain object of the services' fields
function t_mkGroundPanel(onAct: Variant): Variant;
begin
  var fn: TGroundActFn := function (const a: String): Variant begin result := CallFn(onAct, a); end;
  var gp := TGroundPanel.Create(fn);
  var r := NewObj;
  r.el := gp.el;
  r.toggle := procedure (v: Variant) begin if IsUndef(v) then gp.toggle else gp.toggle(Truthy(v)); end;
  r.say := procedure (m: Variant) begin gp.say(m); end;
  r.update := procedure (spec, st, g: Variant)
    begin
      var p := planeFrom(spec, st);
      p.fuel := st.fuel; p.payload := st.payload;
      var gs := TGroundServices.Create;
      gs.push := g.push; gs.bridgeOn := Truthy(g.bridgeOn); gs.bridge := g.bridge; gs.stairs := Truthy(g.stairs); gs.baggage := Truthy(g.baggage);
      gs.fuelTo := g.fuelTo; gs.boardTo := g.boardTo;
      gp.update(p, gs);
    end;
  r.msg := function (v: Variant): String begin result := gp.msg; end;
  result := r;
end;

// the autopilot bar: hooks { action(id), rate(), rateLive(), setRate(d) } (JS); the autopilot and the
// plane (spawned in the air from `sp` = [spec, lat, lon, alt, hdg, speed]) live here
function t_mkApBar(hooks, sp: Variant): Variant;
begin
  var ap := TAutopilot.Create;
  var pl := TPlane.spawn(sp[0], sp[1], sp[2], sp[3], sp[4], sp[5]);
  var h: TApBarHooks;
  h.action := procedure (const id: String) begin CallFn(hooks.action, id); end;
  h.ap := function: TAutopilot begin result := ap; end;
  h.rate := function: Float begin result := JNum(hooks.rate()); end;
  h.rateLive := function: Float begin result := JNum(hooks.rateLive()); end;
  h.setRate := procedure (d: Float) begin CallFn(hooks.setRate, d); end;
  h.plane := function: TPlane begin if Truthy(hooks.noPlane) then result := nil else result := pl; end;
  var bar := TApBar.Create(h);
  var r := NewObj;
  r.el := bar.el;
  r.toggle := procedure (v: Variant) begin if IsUndef(v) then bar.toggle else bar.toggle(Truthy(v)); end;
  r.update := procedure (v: Variant) begin bar.update; end;
  r.getAp := function (v: Variant): Variant begin result := apOut(ap); end;
  r.setAp := procedure (o: Variant) begin apIn(ap, o); end;
  result := r;
end;

function t_setupFlightsPane(hooks: Variant): Variant;
begin
  result := setupFlightsPane(hooks);
end;

// the replay bar: a recording of a plane at t = 0 and `t1`, the playback on it
function t_mkReplayBar(hooks, sp: Variant; t1: Float): Variant;
begin
  var rec := TRecorder.Create;
  var pl := TPlane.spawn(sp[0], sp[1], sp[2], sp[3], sp[4], sp[5]);
  rec.push(0, pl);
  rec.push(t1, pl);
  var bar := TReplayBar.Create(hooks);
  var pb: TPlayback := nil;
  var r := NewObj;
  r.el := bar.el;
  r.show := procedure (v: Variant) begin if Truthy(v) then pb := TPlayback.Create(rec, JNull) else pb := nil; bar.show(pb); end;
  r.update := procedure (v: Variant) begin bar.update(rec.span); end;
  r.pb := function (v: Variant): Variant begin if pb = nil then result := JNull else result := Arr([pb.t, pb.speed, pb.paused]); end;
  r.setT := procedure (v: Variant) begin pb.t := v; end;
  result := r;
end;

procedure ExportForTests2;
begin
  asm
    Object.assign(globalThis.__sw, {
      seasonAt: @t_seasonAt,
      mkChecklistPanel: @t_mkChecklistPanel,
      mkGroundPanel: @t_mkGroundPanel,
      mkApBar: @t_mkApBar,
      setupFlightsPane: @t_setupFlightsPane,
      mkReplayBar: @t_mkReplayBar,
      icing: @t_icing,
      gust: @t_gust,
      gustProbes: @t_gustProbes,
      oro: @t_oro,
      wake: @t_wake,
      typeMass: @t_typeMass,
      turbNear: @t_turbNear,
      turbOmega: @t_turbOmega,
      turbUnit: @t_turbUnit,
      turbSim: @t_turbSim,
      turbModels: @t_turbModels,
      replay: @t_replay,
      flightsave: @t_flightsave,
      aiTraffic: @t_aiTraffic,
      checklist: @t_checklist,
      ground: @t_ground,
      skyglow: @t_skyglow,
      snapRunways: @t_snapRunways,
      inputValue: @t_inputValue,
      liveries: @t_liveries,
      rainbow: @t_rainbow,
      canopyPhys: @t_canopyPhys,
      canopySys: @t_canopySys,
    });
  end;
end;

end.
