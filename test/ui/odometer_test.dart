import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/ui/ui_utils.dart';

VehicleSummary _of(Object? value, {String unit = 'Kilometers'}) =>
    VehicleSummary.fromApi(
      vin: 'XXXSENTETIK012345',
      info: {
        'telemetry': {
          'odometerStatus': {
            'odometerStatusContent': {
              'odometer': {'odometerValue': value},
            },
          },
        },
      },
      vehicleConfig: {
        'unit': {'distanceUnit': unit},
      },
    );

void main() {
  test('araç metre bildirir; kilometre gösterilir', () {
    expect(fmtOdometer(_of(24517864).odometer!), '24.518 km');
    expect(fmtOdometer(_of(950000).odometer!), '950 km');
    expect(fmtOdometer(_of(1234567890).odometer!), '1.234.568 km');
    expect(fmtOdometer(_of(24517864, unit: 'Miles').odometer!), '15.235 mi');
  });

  test('değer yoksa ya da sıfırsa gösterilmez', () {
    expect(_of(null).odometer, isNull);
    expect(_of(0).odometer, isNull);
  });
}
