//
// AUTO-GENERATED FILE, DO NOT MODIFY!
//
// @dart=2.18

// ignore_for_file: unused_element, unused_import
// ignore_for_file: always_put_required_named_parameters_first
// ignore_for_file: constant_identifier_names
// ignore_for_file: lines_longer_than_80_chars

part of openapi.api;

class GalleryPhotoPageDto {
  /// Returns a new [GalleryPhotoPageDto] instance.
  GalleryPhotoPageDto({
    this.items = const [],
    this.nextCursor,
    this.pinCount,
  });

  List<GalleryPhotoDto> items;

  ///
  /// Please note: This property should have been non-nullable! Since the specification file
  /// does not include a default value (using the "default:" property), however, the generated
  /// source code must fall back to having a nullable type.
  /// Consider adding a "default:" property in the specification file to hide this note.
  ///
  String? nextCursor;

  /// Distinct visible pins in the whole scope. Returned on the first page only.
  int? pinCount;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GalleryPhotoPageDto &&
          _deepEquality.equals(other.items, items) &&
          other.nextCursor == nextCursor &&
          other.pinCount == pinCount;

  @override
  int get hashCode =>
      // ignore: unnecessary_parenthesis
      (items.hashCode) +
      (nextCursor == null ? 0 : nextCursor!.hashCode) +
      (pinCount == null ? 0 : pinCount!.hashCode);

  @override
  String toString() =>
      'GalleryPhotoPageDto[items=$items, nextCursor=$nextCursor, pinCount=$pinCount]';

  Map<String, dynamic> toJson() {
    final json = <String, dynamic>{};
    json[r'items'] = this.items;
    if (this.nextCursor != null) {
      json[r'nextCursor'] = this.nextCursor;
    } else {
      json[r'nextCursor'] = null;
    }
    if (this.pinCount != null) {
      json[r'pinCount'] = this.pinCount;
    } else {
      json[r'pinCount'] = null;
    }
    return json;
  }

  /// Returns a new [GalleryPhotoPageDto] instance and imports its values from
  /// [value] if it's a [Map], null otherwise.
  // ignore: prefer_constructors_over_static_methods
  static GalleryPhotoPageDto? fromJson(dynamic value) {
    if (value is Map) {
      final json = value.cast<String, dynamic>();

      // Ensure that the map contains the required keys.
      // Note 1: the values aren't checked for validity beyond being non-null.
      // Note 2: this code is stripped in release mode!
      assert(() {
        requiredKeys.forEach((key) {
          assert(json.containsKey(key),
              'Required key "GalleryPhotoPageDto[$key]" is missing from JSON.');
          assert(json[key] != null,
              'Required key "GalleryPhotoPageDto[$key]" has a null value in JSON.');
        });
        return true;
      }());

      return GalleryPhotoPageDto(
        items: GalleryPhotoDto.listFromJson(json[r'items']),
        nextCursor: mapValueOfType<String>(json, r'nextCursor'),
        pinCount: mapValueOfType<int>(json, r'pinCount'),
      );
    }
    return null;
  }

  static List<GalleryPhotoPageDto> listFromJson(
    dynamic json, {
    bool growable = false,
  }) {
    final result = <GalleryPhotoPageDto>[];
    if (json is List && json.isNotEmpty) {
      for (final row in json) {
        final value = GalleryPhotoPageDto.fromJson(row);
        if (value != null) {
          result.add(value);
        }
      }
    }
    return result.toList(growable: growable);
  }

  static Map<String, GalleryPhotoPageDto> mapFromJson(dynamic json) {
    final map = <String, GalleryPhotoPageDto>{};
    if (json is Map && json.isNotEmpty) {
      json = json.cast<String, dynamic>(); // ignore: parameter_assignments
      for (final entry in json.entries) {
        final value = GalleryPhotoPageDto.fromJson(entry.value);
        if (value != null) {
          map[entry.key] = value;
        }
      }
    }
    return map;
  }

  // maps a json object with a list of GalleryPhotoPageDto-objects as value to a dart map
  static Map<String, List<GalleryPhotoPageDto>> mapListFromJson(
    dynamic json, {
    bool growable = false,
  }) {
    final map = <String, List<GalleryPhotoPageDto>>{};
    if (json is Map && json.isNotEmpty) {
      // ignore: parameter_assignments
      json = json.cast<String, dynamic>();
      for (final entry in json.entries) {
        map[entry.key] = GalleryPhotoPageDto.listFromJson(
          entry.value,
          growable: growable,
        );
      }
    }
    return map;
  }

  /// The list of required keys that must be present in a JSON.
  static const requiredKeys = <String>{
    'items',
  };
}
