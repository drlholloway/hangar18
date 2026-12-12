import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:obd2_protocol/obd2_protocol.dart';

import 'settings.dart';

/// Defaults the app knows for one kind of car, recognized by its VIN:
/// manufacturer data, and whether grouped requests are known to work. They
/// are copied into the car's garage entry the first time its VIN is seen,
/// and are the owner's to change from then on.
class CarProfile {
  const CarProfile({
    required this.id,
    required this.name,
    required this.vinPrefix,
    this.yearCodes = '',
    this.definitions = '',
    this.groupRequests = false,
    this.revision = 1,
    this.retiredKeys = const {},
  });

  final String id;
  final String name;

  /// What the VIN starts with: maker, line and engine.
  final String vinPrefix;

  /// Model-year letters (the VIN's tenth character) this covers; empty for
  /// any year.
  final String yearCodes;

  /// The manufacturer definitions file, as text.
  final String definitions;

  /// Asking for several values per request is known to work on this car.
  final bool groupRequests;

  /// Goes up when [definitions] change, so cars that already have this
  /// profile get the new set.
  final int revision;

  /// Keys earlier versions of [definitions] had and this one dropped, so a
  /// saved copy of an old version can be told from the owner's own work.
  final Set<String> retiredKeys;

  bool matches(String vin) {
    final v = vin.toUpperCase();
    return vinPrefix.isNotEmpty &&
        v.startsWith(vinPrefix) &&
        (yearCodes.isEmpty || (v.length > 9 && yearCodes.contains(v[9])));
  }

  /// [car] with these defaults, if it has not had them yet. Its
  /// manufacturer data is replaced only when there is none, or when what
  /// is saved is an older version of this profile's own; anything the
  /// owner wrote is left alone. A name the app made up ("My car") becomes
  /// the profile's.
  ///
  /// A car that has an older [revision] gets only the new definitions, on
  /// the same condition; its name and settings are the owner's by then.
  Car applyTo(Car car) {
    if (car.profile == id) {
      if (car.profileRevision >= revision) return car;
      return car.copyWith(
        profileRevision: revision,
        extendedJson: definitions.isNotEmpty && _ours(car.extendedJson)
            ? definitions
            : null,
      );
    }
    return car.copyWith(
      profile: id,
      profileRevision: revision,
      name: RegExp(r'^(My car|Car \d+)$').hasMatch(car.name) ? name : null,
      extendedJson: definitions.isNotEmpty && _ours(car.extendedJson)
          ? definitions
          : null,
      groupRequests: groupRequests ? true : null,
    );
  }

  bool _ours(String saved) {
    if (saved.trim().isEmpty) return true;
    try {
      final known = {
        ...retiredKeys,
        for (final x in ExtendedPid.parseJson(definitions)) x.key,
      };
      return ExtendedPid.parseJson(saved).every((x) => known.contains(x.key));
    } on FormatException {
      return false;
    }
  }

  /// Parses the index (`assets/cars/profiles.json`); [read] returns a
  /// definitions file's text by name.
  static Future<List<CarProfile>> parseIndex(
    String index,
    Future<String> Function(String file) read,
  ) async {
    final root = jsonDecode(index);
    final list = root is Map ? root['profiles'] : null;
    return [
      if (list is List)
        for (final p in list)
          if (p is Map && p['id'] is String && p['vin_prefix'] is String)
            CarProfile(
              id: p['id'] as String,
              name: '${p['name'] ?? p['id']}',
              vinPrefix: (p['vin_prefix'] as String).toUpperCase(),
              yearCodes: '${p['year_codes'] ?? ''}'.toUpperCase(),
              definitions: p['definitions'] is String
                  ? await read(p['definitions'] as String)
                  : '',
              groupRequests: p['group_requests'] == true,
              revision: p['revision'] is int ? p['revision'] as int : 1,
              retiredKeys: {
                if (p['retired_keys'] is List)
                  for (final k in p['retired_keys'] as List) '$k',
              },
            ),
    ];
  }
}

/// The profile for [vin], if the app has one.
CarProfile? profileFor(List<CarProfile> profiles, String vin) {
  for (final p in profiles) {
    if (p.matches(vin)) return p;
  }
  return null;
}

/// The profiles that ship with the app. Loaded once at startup; until then
/// (and if the files cannot be read) there are none.
final carProfilesProvider = FutureProvider<List<CarProfile>>(
  (ref) async => CarProfile.parseIndex(
    await rootBundle.loadString('assets/cars/profiles.json'),
    (file) => rootBundle.loadString('assets/cars/$file'),
  ),
);
