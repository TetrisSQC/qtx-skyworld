unit sw.about;

// 1:1 port of NativeJS/src/about.js
// The "Über SkyWorld" pane (index.html data-pane="info"): the version, and
// its picture (about.jpg), shown once it has loaded; without it the
// pane's gradient stays.

interface

uses
  qtx.sysutils, sw.js;

const
  // NativeJS/package.json "version" (JS imports the file; keep in step)
  APP_VERSION = '0.1.0';

// Fill in the version and show the picture when it is there.
procedure initAbout;

implementation

procedure initAbout;
begin
  var v := JDoc.getElementById('ab-version');
  if Truthy(v) then v.textContent := 'Version ' + APP_VERSION;
  var img := JDoc.getElementById('ab-img');
  if not Truthy(img) then exit;
  var show := procedure begin img.hidden := not (JNum(img.naturalWidth) > 0); end;
  if Truthy(img.complete) then show();
  img.addEventListener('load', show);
  img.addEventListener('error', procedure begin img.remove(); end);
end;

end.
