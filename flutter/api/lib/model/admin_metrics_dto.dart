//
// AUTO-GENERATED FILE, DO NOT MODIFY!
//
// @dart=2.18

// ignore_for_file: unused_element, unused_import
// ignore_for_file: always_put_required_named_parameters_first
// ignore_for_file: constant_identifier_names
// ignore_for_file: lines_longer_than_80_chars

part of openapi.api;

class AdminMetricsDto {
  /// Returns a new [AdminMetricsDto] instance.
  AdminMetricsDto({
    required this.dailyActiveUsers,
    required this.emailsFailed,
    required this.emailsPending,
    required this.emailsSent,
    required this.monthlyActiveUsers,
    required this.newGroups,
    required this.newGroupsPrevious,
    required this.newLikes,
    required this.newLikesPrevious,
    required this.newPhotos,
    required this.newPhotosPrevious,
    required this.newPins,
    required this.newPinsPrevious,
    required this.newUsers,
    required this.newUsersPrevious,
    required this.openReports,
    required this.totalGroups,
    required this.totalLikes,
    required this.totalPhotos,
    required this.totalPins,
    required this.totalUsers,
    required this.verifiedUsers,
    required this.weeklyActiveUsers,
    this.daily = const [],
    required this.generatedAt,
  });

  /// Minimum value: 0
  int dailyActiveUsers;

  /// Minimum value: 0
  int emailsFailed;

  /// Minimum value: 0
  int emailsPending;

  /// Minimum value: 0
  int emailsSent;

  /// Minimum value: 0
  int monthlyActiveUsers;

  /// Minimum value: 0
  int newGroups;

  /// Minimum value: 0
  int newGroupsPrevious;

  /// Minimum value: 0
  int newLikes;

  /// Minimum value: 0
  int newLikesPrevious;

  /// Minimum value: 0
  int newPhotos;

  /// Minimum value: 0
  int newPhotosPrevious;

  /// Minimum value: 0
  int newPins;

  /// Minimum value: 0
  int newPinsPrevious;

  /// Minimum value: 0
  int newUsers;

  /// Minimum value: 0
  int newUsersPrevious;

  /// Minimum value: 0
  int openReports;

  /// Minimum value: 0
  int totalGroups;

  /// Minimum value: 0
  int totalLikes;

  /// Minimum value: 0
  int totalPhotos;

  /// Minimum value: 0
  int totalPins;

  /// Minimum value: 0
  int totalUsers;

  /// Minimum value: 0
  int verifiedUsers;

  /// Minimum value: 0
  int weeklyActiveUsers;

  /// One entry per UTC day, oldest first, including days without activity.
  List<AdminMetricsDayDto> daily;

  DateTime generatedAt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AdminMetricsDto &&
          other.dailyActiveUsers == dailyActiveUsers &&
          other.emailsFailed == emailsFailed &&
          other.emailsPending == emailsPending &&
          other.emailsSent == emailsSent &&
          other.monthlyActiveUsers == monthlyActiveUsers &&
          other.newGroups == newGroups &&
          other.newGroupsPrevious == newGroupsPrevious &&
          other.newLikes == newLikes &&
          other.newLikesPrevious == newLikesPrevious &&
          other.newPhotos == newPhotos &&
          other.newPhotosPrevious == newPhotosPrevious &&
          other.newPins == newPins &&
          other.newPinsPrevious == newPinsPrevious &&
          other.newUsers == newUsers &&
          other.newUsersPrevious == newUsersPrevious &&
          other.openReports == openReports &&
          other.totalGroups == totalGroups &&
          other.totalLikes == totalLikes &&
          other.totalPhotos == totalPhotos &&
          other.totalPins == totalPins &&
          other.totalUsers == totalUsers &&
          other.verifiedUsers == verifiedUsers &&
          other.weeklyActiveUsers == weeklyActiveUsers &&
          _deepEquality.equals(other.daily, daily) &&
          other.generatedAt == generatedAt;

  @override
  int get hashCode =>
      // ignore: unnecessary_parenthesis
      (dailyActiveUsers.hashCode) +
      (emailsFailed.hashCode) +
      (emailsPending.hashCode) +
      (emailsSent.hashCode) +
      (monthlyActiveUsers.hashCode) +
      (newGroups.hashCode) +
      (newGroupsPrevious.hashCode) +
      (newLikes.hashCode) +
      (newLikesPrevious.hashCode) +
      (newPhotos.hashCode) +
      (newPhotosPrevious.hashCode) +
      (newPins.hashCode) +
      (newPinsPrevious.hashCode) +
      (newUsers.hashCode) +
      (newUsersPrevious.hashCode) +
      (openReports.hashCode) +
      (totalGroups.hashCode) +
      (totalLikes.hashCode) +
      (totalPhotos.hashCode) +
      (totalPins.hashCode) +
      (totalUsers.hashCode) +
      (verifiedUsers.hashCode) +
      (weeklyActiveUsers.hashCode) +
      (daily.hashCode) +
      (generatedAt.hashCode);

  @override
  String toString() =>
      'AdminMetricsDto[dailyActiveUsers=$dailyActiveUsers, emailsFailed=$emailsFailed, emailsPending=$emailsPending, emailsSent=$emailsSent, monthlyActiveUsers=$monthlyActiveUsers, newGroups=$newGroups, newGroupsPrevious=$newGroupsPrevious, newLikes=$newLikes, newLikesPrevious=$newLikesPrevious, newPhotos=$newPhotos, newPhotosPrevious=$newPhotosPrevious, newPins=$newPins, newPinsPrevious=$newPinsPrevious, newUsers=$newUsers, newUsersPrevious=$newUsersPrevious, openReports=$openReports, totalGroups=$totalGroups, totalLikes=$totalLikes, totalPhotos=$totalPhotos, totalPins=$totalPins, totalUsers=$totalUsers, verifiedUsers=$verifiedUsers, weeklyActiveUsers=$weeklyActiveUsers, daily=$daily, generatedAt=$generatedAt]';

  Map<String, dynamic> toJson() {
    final json = <String, dynamic>{};
    json[r'dailyActiveUsers'] = this.dailyActiveUsers;
    json[r'emailsFailed'] = this.emailsFailed;
    json[r'emailsPending'] = this.emailsPending;
    json[r'emailsSent'] = this.emailsSent;
    json[r'monthlyActiveUsers'] = this.monthlyActiveUsers;
    json[r'newGroups'] = this.newGroups;
    json[r'newGroupsPrevious'] = this.newGroupsPrevious;
    json[r'newLikes'] = this.newLikes;
    json[r'newLikesPrevious'] = this.newLikesPrevious;
    json[r'newPhotos'] = this.newPhotos;
    json[r'newPhotosPrevious'] = this.newPhotosPrevious;
    json[r'newPins'] = this.newPins;
    json[r'newPinsPrevious'] = this.newPinsPrevious;
    json[r'newUsers'] = this.newUsers;
    json[r'newUsersPrevious'] = this.newUsersPrevious;
    json[r'openReports'] = this.openReports;
    json[r'totalGroups'] = this.totalGroups;
    json[r'totalLikes'] = this.totalLikes;
    json[r'totalPhotos'] = this.totalPhotos;
    json[r'totalPins'] = this.totalPins;
    json[r'totalUsers'] = this.totalUsers;
    json[r'verifiedUsers'] = this.verifiedUsers;
    json[r'weeklyActiveUsers'] = this.weeklyActiveUsers;
    json[r'daily'] = this.daily;
    json[r'generatedAt'] = this.generatedAt.toUtc().toIso8601String();
    return json;
  }

  /// Returns a new [AdminMetricsDto] instance and imports its values from
  /// [value] if it's a [Map], null otherwise.
  // ignore: prefer_constructors_over_static_methods
  static AdminMetricsDto? fromJson(dynamic value) {
    if (value is Map) {
      final json = value.cast<String, dynamic>();

      // Ensure that the map contains the required keys.
      // Note 1: the values aren't checked for validity beyond being non-null.
      // Note 2: this code is stripped in release mode!
      assert(() {
        requiredKeys.forEach((key) {
          assert(json.containsKey(key),
              'Required key "AdminMetricsDto[$key]" is missing from JSON.');
          assert(json[key] != null,
              'Required key "AdminMetricsDto[$key]" has a null value in JSON.');
        });
        return true;
      }());

      return AdminMetricsDto(
        dailyActiveUsers: mapValueOfType<int>(json, r'dailyActiveUsers')!,
        emailsFailed: mapValueOfType<int>(json, r'emailsFailed')!,
        emailsPending: mapValueOfType<int>(json, r'emailsPending')!,
        emailsSent: mapValueOfType<int>(json, r'emailsSent')!,
        monthlyActiveUsers: mapValueOfType<int>(json, r'monthlyActiveUsers')!,
        newGroups: mapValueOfType<int>(json, r'newGroups')!,
        newGroupsPrevious: mapValueOfType<int>(json, r'newGroupsPrevious')!,
        newLikes: mapValueOfType<int>(json, r'newLikes')!,
        newLikesPrevious: mapValueOfType<int>(json, r'newLikesPrevious')!,
        newPhotos: mapValueOfType<int>(json, r'newPhotos')!,
        newPhotosPrevious: mapValueOfType<int>(json, r'newPhotosPrevious')!,
        newPins: mapValueOfType<int>(json, r'newPins')!,
        newPinsPrevious: mapValueOfType<int>(json, r'newPinsPrevious')!,
        newUsers: mapValueOfType<int>(json, r'newUsers')!,
        newUsersPrevious: mapValueOfType<int>(json, r'newUsersPrevious')!,
        openReports: mapValueOfType<int>(json, r'openReports')!,
        totalGroups: mapValueOfType<int>(json, r'totalGroups')!,
        totalLikes: mapValueOfType<int>(json, r'totalLikes')!,
        totalPhotos: mapValueOfType<int>(json, r'totalPhotos')!,
        totalPins: mapValueOfType<int>(json, r'totalPins')!,
        totalUsers: mapValueOfType<int>(json, r'totalUsers')!,
        verifiedUsers: mapValueOfType<int>(json, r'verifiedUsers')!,
        weeklyActiveUsers: mapValueOfType<int>(json, r'weeklyActiveUsers')!,
        daily: AdminMetricsDayDto.listFromJson(json[r'daily']),
        generatedAt: mapDateTime(json, r'generatedAt', r'')!,
      );
    }
    return null;
  }

  static List<AdminMetricsDto> listFromJson(
    dynamic json, {
    bool growable = false,
  }) {
    final result = <AdminMetricsDto>[];
    if (json is List && json.isNotEmpty) {
      for (final row in json) {
        final value = AdminMetricsDto.fromJson(row);
        if (value != null) {
          result.add(value);
        }
      }
    }
    return result.toList(growable: growable);
  }

  static Map<String, AdminMetricsDto> mapFromJson(dynamic json) {
    final map = <String, AdminMetricsDto>{};
    if (json is Map && json.isNotEmpty) {
      json = json.cast<String, dynamic>(); // ignore: parameter_assignments
      for (final entry in json.entries) {
        final value = AdminMetricsDto.fromJson(entry.value);
        if (value != null) {
          map[entry.key] = value;
        }
      }
    }
    return map;
  }

  // maps a json object with a list of AdminMetricsDto-objects as value to a dart map
  static Map<String, List<AdminMetricsDto>> mapListFromJson(
    dynamic json, {
    bool growable = false,
  }) {
    final map = <String, List<AdminMetricsDto>>{};
    if (json is Map && json.isNotEmpty) {
      // ignore: parameter_assignments
      json = json.cast<String, dynamic>();
      for (final entry in json.entries) {
        map[entry.key] = AdminMetricsDto.listFromJson(
          entry.value,
          growable: growable,
        );
      }
    }
    return map;
  }

  /// The list of required keys that must be present in a JSON.
  static const requiredKeys = <String>{
    'dailyActiveUsers',
    'emailsFailed',
    'emailsPending',
    'emailsSent',
    'monthlyActiveUsers',
    'newGroups',
    'newGroupsPrevious',
    'newLikes',
    'newLikesPrevious',
    'newPhotos',
    'newPhotosPrevious',
    'newPins',
    'newPinsPrevious',
    'newUsers',
    'newUsersPrevious',
    'openReports',
    'totalGroups',
    'totalLikes',
    'totalPhotos',
    'totalPins',
    'totalUsers',
    'verifiedUsers',
    'weeklyActiveUsers',
    'daily',
    'generatedAt',
  };
}
