//
// AUTO-GENERATED FILE, DO NOT MODIFY!
//
// @dart=2.18

// ignore_for_file: unused_element, unused_import
// ignore_for_file: always_put_required_named_parameters_first
// ignore_for_file: constant_identifier_names
// ignore_for_file: lines_longer_than_80_chars

part of openapi.api;

class BootstrapApi {
  BootstrapApi([ApiClient? apiClient])
      : apiClient = apiClient ?? defaultApiClient;

  final ApiClient apiClient;

  /// Fetch consolidated initial application state or incremental delta
  ///
  /// Returns the authenticated user's profile, XP, like count, achievements, joined groups, custom group pin design catalogs, and deduplicated pin updates in a single response. Pass the previous syncCursor as since for incremental updates.
  ///
  /// Note: This method returns the HTTP [Response].
  ///
  /// Parameters:
  ///
  /// * [DateTime] since:
  ///   Optional server syncCursor timestamp from a previous bootstrap response
  Future<Response> syncBootstrapWithHttpInfo({
    DateTime? since,
  }) async {
    // ignore: prefer_const_declarations
    final path = r'/api/v3/sync/bootstrap';

    // ignore: prefer_final_locals
    Object? postBody;

    final queryParams = <QueryParam>[];
    final headerParams = <String, String>{};
    final formParams = <String, String>{};

    if (since != null) {
      queryParams.addAll(_queryParams('', 'since', since));
    }

    const contentTypes = <String>[];

    return apiClient.invokeAPI(
      path,
      'GET',
      queryParams,
      postBody,
      headerParams,
      formParams,
      contentTypes.isEmpty ? null : contentTypes.first,
    );
  }

  /// Fetch consolidated initial application state or incremental delta
  ///
  /// Returns the authenticated user's profile, XP, like count, achievements, joined groups, custom group pin design catalogs, and deduplicated pin updates in a single response. Pass the previous syncCursor as since for incremental updates.
  ///
  /// Parameters:
  ///
  /// * [DateTime] since:
  ///   Optional server syncCursor timestamp from a previous bootstrap response
  Future<BootstrapSyncDto?> syncBootstrap({
    DateTime? since,
  }) async {
    final response = await syncBootstrapWithHttpInfo(
      since: since,
    );
    if (response.statusCode >= HttpStatus.badRequest) {
      throw ApiException(response.statusCode, await _decodeBodyBytes(response));
    }
    // When a remote server returns no body with a status of 204, we shall not decode it.
    // At the time of writing this, `dart:convert` will throw an "Unexpected end of input"
    // FormatException when trying to decode an empty string.
    if (response.body.isNotEmpty &&
        response.statusCode != HttpStatus.noContent) {
      return await apiClient.deserializeAsync(
        await _decodeBodyBytes(response),
        'BootstrapSyncDto',
      ) as BootstrapSyncDto;
    }
    return null;
  }
}
