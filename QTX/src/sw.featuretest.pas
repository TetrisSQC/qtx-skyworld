unit sw.featuretest;

interface

uses
  qtx.sysutils, sw.js, sw.math;

procedure RunFeatureTest(x, y, z: Float);

implementation

procedure RunFeatureTest(x, y, z: Float);
begin
  ConsoleLog(x - (y - z));
  ConsoleLog(x / (y * z));
  ConsoleLog(x * (y * z));
  ConsoleLog(x + (y + z));
  ConsoleLog(x - (y + z));
  ConsoleLog(x / (y / z));
  ConsoleLog(x * (y / z));
  ConsoleLog((x + y) * z);
end;

end.
