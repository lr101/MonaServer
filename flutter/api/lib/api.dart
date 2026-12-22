//
// AUTO-GENERATED FILE, DO NOT MODIFY!
//
// @dart=2.18

// ignore_for_file: unused_element, unused_import
// ignore_for_file: always_put_required_named_parameters_first
// ignore_for_file: constant_identifier_names
// ignore_for_file: lines_longer_than_80_chars

library openapi.api;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:http/http.dart';
import 'package:intl/intl.dart';
import 'package:meta/meta.dart';

part 'api_client.dart';
part 'api_helper.dart';
part 'api_exception.dart';
part 'auth/authentication.dart';
part 'auth/api_key_auth.dart';
part 'auth/oauth.dart';
part 'auth/http_basic_auth.dart';
part 'auth/http_bearer_auth.dart';

part 'api/admin_api.dart';
part 'api/admin_audit_api.dart';
part 'api/admin_campaigns_api.dart';
part 'api/admin_metrics_api.dart';
part 'api/admin_reports_api.dart';
part 'api/admin_users_api.dart';
part 'api/auth_api.dart';
part 'api/batch_api.dart';
part 'api/bootstrap_api.dart';
part 'api/gallery_api.dart';
part 'api/group_pin_designs_api.dart';
part 'api/groups_api.dart';
part 'api/likes_api.dart';
part 'api/members_api.dart';
part 'api/pins_api.dart';
part 'api/public_api.dart';
part 'api/public_auth_api.dart';
part 'api/ranking_api.dart';
part 'api/report_api.dart';
part 'api/session_auth_api.dart';
part 'api/users_api.dart';

part 'model/admin_audit_event_dto.dart';
part 'model/admin_audit_page_dto.dart';
part 'model/admin_campaign_channel.dart';
part 'model/admin_campaign_content_dto.dart';
part 'model/admin_campaign_create_request_dto.dart';
part 'model/admin_campaign_dto.dart';
part 'model/admin_campaign_page_dto.dart';
part 'model/admin_campaign_revision_request_dto.dart';
part 'model/admin_campaign_status.dart';
part 'model/admin_campaign_update_request_dto.dart';
part 'model/admin_login_link_campaign_request_dto.dart';
part 'model/admin_mail_dto.dart';
part 'model/admin_metrics_day_dto.dart';
part 'model/admin_metrics_dto.dart';
part 'model/admin_report_dto.dart';
part 'model/admin_report_note_dto.dart';
part 'model/admin_report_note_page_dto.dart';
part 'model/admin_report_note_request_dto.dart';
part 'model/admin_report_page_dto.dart';
part 'model/admin_report_status.dart';
part 'model/admin_report_target_dto.dart';
part 'model/admin_report_update_request_dto.dart';
part 'model/admin_security_state.dart';
part 'model/admin_user_details_dto.dart';
part 'model/admin_user_dto.dart';
part 'model/admin_user_page_dto.dart';
part 'model/admin_user_update_dto.dart';
part 'model/api_error_dto.dart';
part 'model/batch_read_item.dart';
part 'model/batch_read_request.dart';
part 'model/batch_read_response.dart';
part 'model/batch_read_result.dart';
part 'model/bootstrap_sync_dto.dart';
part 'model/create_group_dto.dart';
part 'model/create_like_dto.dart';
part 'model/email_link_exchange_request_dto.dart';
part 'model/email_link_exchange_response_dto.dart';
part 'model/email_link_request_accepted_dto.dart';
part 'model/email_link_request_dto.dart';
part 'model/email_login_code_exchange_request_dto.dart';
part 'model/gallery_photo_dto.dart';
part 'model/gallery_photo_page_dto.dart';
part 'model/group_achievements_dto_inner.dart';
part 'model/group_dto.dart';
part 'model/group_pin_design_badge.dart';
part 'model/group_pin_design_catalog_dto.dart';
part 'model/group_pin_design_dto.dart';
part 'model/group_pin_design_shape.dart';
part 'model/group_pin_design_style.dart';
part 'model/group_progression_dto.dart';
part 'model/group_ranking_dto_inner.dart';
part 'model/groups_sync_dto.dart';
part 'model/info_dto.dart';
part 'model/map_info_dto.dart';
part 'model/member_response_dto.dart';
part 'model/nearby_pin_dto.dart';
part 'model/nearby_pins_dto.dart';
part 'model/notification_dto.dart';
part 'model/photo_resolve_item_dto.dart';
part 'model/photo_resolve_request_dto.dart';
part 'model/photo_resolve_response_dto.dart';
part 'model/pin_like_dto.dart';
part 'model/pin_photo_dto.dart';
part 'model/pin_photo_request_dto.dart';
part 'model/pin_presence_request_dto.dart';
part 'model/pin_request_dto.dart';
part 'model/pin_with_optional_image_dto.dart';
part 'model/pins_sync_dto.dart';
part 'model/profile_progression_dto.dart';
part 'model/ranking_search_dto_inner.dart';
part 'model/recovery_complete_request_dto.dart';
part 'model/refresh_token_request_dto.dart';
part 'model/report_dto.dart';
part 'model/season_dto.dart';
part 'model/season_item_dto.dart';
part 'model/session_revoke_request_dto.dart';
part 'model/status.dart';
part 'model/sync_dto.dart';
part 'model/sync_dto_group_updates_inner.dart';
part 'model/token_response_dto.dart';
part 'model/update_group_dto.dart';
part 'model/update_group_pin_design_catalog_dto.dart';
part 'model/user_achievements_dto_inner.dart';
part 'model/user_info_dto.dart';
part 'model/user_likes_dto.dart';
part 'model/user_login_request.dart';
part 'model/user_ranking_dto_inner.dart';
part 'model/user_request_dto.dart';
part 'model/user_update_dto.dart';
part 'model/user_update_response_dto.dart';
part 'model/user_xp_dto.dart';

/// An [ApiClient] instance that uses the default values obtained from
/// the OpenAPI specification file.
var defaultApiClient = ApiClient();

const _delimiters = {'csv': ',', 'ssv': ' ', 'tsv': '\t', 'pipes': '|'};
const _dateEpochMarker = 'epoch';
const _deepEquality = DeepCollectionEquality();
final _dateFormatter = DateFormat('yyyy-MM-dd');
final _regList = RegExp(r'^List<(.*)>$');
final _regSet = RegExp(r'^Set<(.*)>$');
final _regMap = RegExp(r'^Map<String,(.*)>$');

bool _isEpochMarker(String? pattern) =>
    pattern == _dateEpochMarker || pattern == '/$_dateEpochMarker/';
