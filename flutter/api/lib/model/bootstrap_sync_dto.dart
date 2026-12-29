//
// AUTO-GENERATED FILE, DO NOT MODIFY!
//
// @dart=2.18

// ignore_for_file: unused_element, unused_import
// ignore_for_file: always_put_required_named_parameters_first
// ignore_for_file: constant_identifier_names
// ignore_for_file: lines_longer_than_80_chars

part of openapi.api;

class BootstrapSyncDto {
  /// Returns a new [BootstrapSyncDto] instance.
  BootstrapSyncDto({
    this.achievements = const [],
    this.achievementsUnchanged,
    this.deletedPins = const [],
    required this.fullSync,
    this.groupPinDesigns = const {},
    this.groups = const [],
    this.pins = const [],
    this.profilePinIds = const [],
    required this.syncCursor,
    required this.user,
    required this.userLikeCount,
    this.userProfileImage,
    this.userProfileImageSmall,
    required this.userXp,
  });

  List<UserAchievementsDtoInner> achievements;

  ///
  /// Please note: This property should have been non-nullable! Since the specification file
  /// does not include a default value (using the "default:" property), however, the generated
  /// source code must fall back to having a nullable type.
  /// Consider adding a "default:" property in the specification file to hide this note.
  ///
  bool? achievementsUnchanged;

  List<String> deletedPins;

  bool fullSync;

  Map<String, GroupPinDesignCatalogDto> groupPinDesigns;

  List<GroupDto> groups;

  List<PinWithOptionalImageDto> pins;

  List<String> profilePinIds;

  DateTime syncCursor;

  UserInfoDto user;

  int userLikeCount;

  ///
  /// Please note: This property should have been non-nullable! Since the specification file
  /// does not include a default value (using the "default:" property), however, the generated
  /// source code must fall back to having a nullable type.
  /// Consider adding a "default:" property in the specification file to hide this note.
  ///
  String? userProfileImage;

  ///
  /// Please note: This property should have been non-nullable! Since the specification file
  /// does not include a default value (using the "default:" property), however, the generated
  /// source code must fall back to having a nullable type.
  /// Consider adding a "default:" property in the specification file to hide this note.
  ///
  String? userProfileImageSmall;

  UserXpDto userXp;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BootstrapSyncDto &&
          _deepEquality.equals(other.achievements, achievements) &&
          other.achievementsUnchanged == achievementsUnchanged &&
          _deepEquality.equals(other.deletedPins, deletedPins) &&
          other.fullSync == fullSync &&
          _deepEquality.equals(other.groupPinDesigns, groupPinDesigns) &&
          _deepEquality.equals(other.groups, groups) &&
          _deepEquality.equals(other.pins, pins) &&
          _deepEquality.equals(other.profilePinIds, profilePinIds) &&
          other.syncCursor == syncCursor &&
          other.user == user &&
          other.userLikeCount == userLikeCount &&
          other.userProfileImage == userProfileImage &&
          other.userProfileImageSmall == userProfileImageSmall &&
          other.userXp == userXp;

  @override
  int get hashCode =>
      // ignore: unnecessary_parenthesis
      (achievements.hashCode) +
      (achievementsUnchanged == null ? 0 : achievementsUnchanged!.hashCode) +
      (deletedPins.hashCode) +
      (fullSync.hashCode) +
      (groupPinDesigns.hashCode) +
      (groups.hashCode) +
      (pins.hashCode) +
      (profilePinIds.hashCode) +
      (syncCursor.hashCode) +
      (user.hashCode) +
      (userLikeCount.hashCode) +
      (userProfileImage == null ? 0 : userProfileImage!.hashCode) +
      (userProfileImageSmall == null ? 0 : userProfileImageSmall!.hashCode) +
      (userXp.hashCode);

  @override
  String toString() =>
      'BootstrapSyncDto[achievements=$achievements, achievementsUnchanged=$achievementsUnchanged, deletedPins=$deletedPins, fullSync=$fullSync, groupPinDesigns=$groupPinDesigns, groups=$groups, pins=$pins, profilePinIds=$profilePinIds, syncCursor=$syncCursor, user=$user, userLikeCount=$userLikeCount, userProfileImage=$userProfileImage, userProfileImageSmall=$userProfileImageSmall, userXp=$userXp]';

  Map<String, dynamic> toJson() {
    final json = <String, dynamic>{};
    json[r'achievements'] = this.achievements;
    if (this.achievementsUnchanged != null) {
      json[r'achievementsUnchanged'] = this.achievementsUnchanged;
    } else {
      json[r'achievementsUnchanged'] = null;
    }
    json[r'deletedPins'] = this.deletedPins;
    json[r'fullSync'] = this.fullSync;
    json[r'groupPinDesigns'] = this.groupPinDesigns;
    json[r'groups'] = this.groups;
    json[r'pins'] = this.pins;
    json[r'profilePinIds'] = this.profilePinIds;
    json[r'syncCursor'] = this.syncCursor.toUtc().toIso8601String();
    json[r'user'] = this.user;
    json[r'userLikeCount'] = this.userLikeCount;
    if (this.userProfileImage != null) {
      json[r'userProfileImage'] = this.userProfileImage;
    } else {
      json[r'userProfileImage'] = null;
    }
    if (this.userProfileImageSmall != null) {
      json[r'userProfileImageSmall'] = this.userProfileImageSmall;
    } else {
      json[r'userProfileImageSmall'] = null;
    }
    json[r'userXp'] = this.userXp;
    return json;
  }

  /// Returns a new [BootstrapSyncDto] instance and imports its values from
  /// [value] if it's a [Map], null otherwise.
  // ignore: prefer_constructors_over_static_methods
  static BootstrapSyncDto? fromJson(dynamic value) {
    if (value is Map) {
      final json = value.cast<String, dynamic>();

      // Ensure that the map contains the required keys.
      // Note 1: the values aren't checked for validity beyond being non-null.
      // Note 2: this code is stripped in release mode!
      assert(() {
        requiredKeys.forEach((key) {
          assert(json.containsKey(key),
              'Required key "BootstrapSyncDto[$key]" is missing from JSON.');
          assert(json[key] != null,
              'Required key "BootstrapSyncDto[$key]" has a null value in JSON.');
        });
        return true;
      }());

      return BootstrapSyncDto(
        achievements:
            UserAchievementsDtoInner.listFromJson(json[r'achievements']),
        achievementsUnchanged:
            mapValueOfType<bool>(json, r'achievementsUnchanged'),
        deletedPins: json[r'deletedPins'] is Iterable
            ? (json[r'deletedPins'] as Iterable)
                .cast<String>()
                .toList(growable: false)
            : const [],
        fullSync: mapValueOfType<bool>(json, r'fullSync')!,
        groupPinDesigns:
            GroupPinDesignCatalogDto.mapFromJson(json[r'groupPinDesigns']),
        groups: GroupDto.listFromJson(json[r'groups']),
        pins: PinWithOptionalImageDto.listFromJson(json[r'pins']),
        profilePinIds: json[r'profilePinIds'] is Iterable
            ? (json[r'profilePinIds'] as Iterable)
                .cast<String>()
                .toList(growable: false)
            : const [],
        syncCursor: mapDateTime(json, r'syncCursor', r'')!,
        user: UserInfoDto.fromJson(json[r'user'])!,
        userLikeCount: mapValueOfType<int>(json, r'userLikeCount')!,
        userProfileImage: mapValueOfType<String>(json, r'userProfileImage'),
        userProfileImageSmall:
            mapValueOfType<String>(json, r'userProfileImageSmall'),
        userXp: UserXpDto.fromJson(json[r'userXp'])!,
      );
    }
    return null;
  }

  static List<BootstrapSyncDto> listFromJson(
    dynamic json, {
    bool growable = false,
  }) {
    final result = <BootstrapSyncDto>[];
    if (json is List && json.isNotEmpty) {
      for (final row in json) {
        final value = BootstrapSyncDto.fromJson(row);
        if (value != null) {
          result.add(value);
        }
      }
    }
    return result.toList(growable: growable);
  }

  static Map<String, BootstrapSyncDto> mapFromJson(dynamic json) {
    final map = <String, BootstrapSyncDto>{};
    if (json is Map && json.isNotEmpty) {
      json = json.cast<String, dynamic>(); // ignore: parameter_assignments
      for (final entry in json.entries) {
        final value = BootstrapSyncDto.fromJson(entry.value);
        if (value != null) {
          map[entry.key] = value;
        }
      }
    }
    return map;
  }

  // maps a json object with a list of BootstrapSyncDto-objects as value to a dart map
  static Map<String, List<BootstrapSyncDto>> mapListFromJson(
    dynamic json, {
    bool growable = false,
  }) {
    final map = <String, List<BootstrapSyncDto>>{};
    if (json is Map && json.isNotEmpty) {
      // ignore: parameter_assignments
      json = json.cast<String, dynamic>();
      for (final entry in json.entries) {
        map[entry.key] = BootstrapSyncDto.listFromJson(
          entry.value,
          growable: growable,
        );
      }
    }
    return map;
  }

  /// The list of required keys that must be present in a JSON.
  static const requiredKeys = <String>{
    'achievements',
    'deletedPins',
    'fullSync',
    'groupPinDesigns',
    'groups',
    'pins',
    'profilePinIds',
    'syncCursor',
    'user',
    'userLikeCount',
    'userXp',
  };
}
