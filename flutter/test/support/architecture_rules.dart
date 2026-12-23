import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

const _pureDart = {
  'dart:async',
  'dart:collection',
  'dart:convert',
  'dart:core',
  'dart:math',
  'dart:typed_data',
};

List<String> architectureViolations(String file, String source) {
  final path = Uri(path: file).normalizePath().path;
  return [
    for (final target in _directiveTargets(source))
      if (_resolve(path, target) case final resolved
          when !_allowed(path, resolved))
        '$path -> $resolved',
  ];
}

Iterable<String> _directiveTargets(String source) sync* {
  final unit = parseString(content: source, throwIfDiagnostics: false).unit;
  for (final directive in unit.directives.whereType<UriBasedDirective>()) {
    yield* [
      directive.uri.stringValue,
      if (directive is NamespaceDirective)
        ...directive.configurations.map((config) => config.uri.stringValue),
    ].whereType<String>();
  }
}

String _resolve(String path, String target) =>
    target.startsWith('package:buff_lisa/')
    ? Uri(path: 'lib/${target.substring('package:buff_lisa/'.length)}')
          .normalizePath()
          .path
    : Uri.parse(target).hasScheme
    ? target
    : Uri(path: path).resolve(target).normalizePath().path;

List<String> generatedApiViolations(
  Map<String, String> sources, {
  required Set<String> legacyPaths,
}) {
  final using = {
    for (final MapEntry(key: path, value: source) in sources.entries)
      if (!path.split('/').contains('data') &&
          _directiveTargets(source)
              .any((target) => target.startsWith('package:openapi/')))
        path,
  };
  return [
    for (final path in using.difference(legacyPaths))
      '$path uses package:openapi. Convert generated types to app models in a data folder.',
    for (final path in legacyPaths.difference(using))
      '$path no longer uses package:openapi. Remove it from the legacy list.',
  ];
}

List<String> silentCatchViolations(String path, String source) {
  final result = parseString(content: source, throwIfDiagnostics: false);
  final visitor = _SilentCatchVisitor(source);
  result.unit.accept(visitor);
  const advice =
      'swallows a failure. Handle, propagate or report it with reportFailure from '
      'lib/core/diagnostics/failure_reporter.dart, or state inside the block why '
      'silence is right: // ignore: silent_catch, <reason>';
  return [
    for (final block in visitor.silentBlocks)
      '$path:${result.lineInfo.getLocation(block.offset).lineNumber} $advice',
  ];
}

class _SilentCatchVisitor extends RecursiveAstVisitor<void> {
  _SilentCatchVisitor(this._source);

  static final _reasonedException = RegExp(r'// ignore: silent_catch, \S');

  final String _source;
  final silentBlocks = <Block>[];

  void _check(Block block) {
    final isEmpty = block.statements.every((it) => it is EmptyStatement);
    final text = _source.substring(block.offset, block.end);
    if (isEmpty && !_reasonedException.hasMatch(text)) silentBlocks.add(block);
  }

  void _checkHandler(Expression handler) {
    if (handler case FunctionExpression(
      body: BlockFunctionBody(:final block),
    )) {
      _check(block);
    }
  }

  @override
  void visitCatchClause(CatchClause node) {
    _check(node.body);
    super.visitCatchClause(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    final target = node.leftHandSide.toSource().split('.').last;
    if (target == 'onError') _checkHandler(node.rightHandSide);
    super.visitAssignmentExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (const {'catchError', 'handleError'}.contains(node.methodName.name)) {
      if (node.argumentList.arguments.firstOrNull case final Expression first) {
        _checkHandler(first);
      }
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitNamedArgument(NamedArgument node) {
    if (node.name.lexeme == 'onError') _checkHandler(node.argumentExpression);
    super.visitNamedArgument(node);
  }
}

bool _flutterUi(String target) =>
    target.startsWith('package:flutter/') ||
    target.startsWith('package:material_ui/') ||
    target.startsWith('package:cupertino_ui/');

bool _allowed(String file, String target) {
  if (file == 'lib/main.dart') {
    return target == 'package:flutter/widgets.dart' ||
        target == 'lib/app/bootstrap.dart' ||
        target == 'lib/app/production_bootstrap.dart';
  }
  final pure = _pureDart.contains(target);
  final core = target.startsWith('lib/core/');
  final shared = target.startsWith('lib/shared/');
  final feature = RegExp('^lib/features/([^/]+)/(domain|data|presentation)/')
      .firstMatch(file);
  if (file == 'lib/app/app_configuration.dart') return pure;
  if (file == 'lib/app/app.dart' || file == 'lib/app/bootstrap.dart') {
    return pure ||
        _flutterUi(target) ||
        target.startsWith('package:flutter_riverpod/') ||
        target.startsWith('lib/util/routing/') ||
        target.startsWith('lib/util/theme/') ||
        target.startsWith('lib/core/diagnostics/') ||
        target == 'lib/app/app_configuration.dart' ||
        target == 'lib/app/routing/app_router.dart' ||
        target == 'lib/app/lifecycle/sync_lifecycle.dart' ||
        target == 'lib/app/lifecycle/app_link_lifecycle.dart' ||
        target == 'lib/app/update/app_update_guard.dart' ||
        target == 'lib/features/progression/presentation/xp_gain_banner.dart' ||
        target ==
            'lib/features/web_install/presentation/web_install_prompt_host.dart';
  }
  if (file.startsWith('lib/core/')) return pure || core;
  if (file.startsWith('lib/shared/')) {
    return pure || shared || _flutterUi(target);
  }
  if (feature == null) return true;
  final root = 'lib/features/${feature.group(1)}/';
  switch (feature.group(2)) {
    case 'domain':
      return pure || core || target.startsWith('${root}domain/');
    case 'presentation':
      return pure ||
          core ||
          shared ||
          target.startsWith('${root}presentation/') ||
          (target.startsWith('${root}domain/') &&
              !target.endsWith('_repository.dart')) ||
          _flutterUi(target) ||
          target.startsWith('package:flutter_riverpod/') ||
          target.startsWith('package:riverpod_annotation/');
    case 'data':
      return pure ||
          core ||
          target.startsWith('${root}domain/') ||
          target.startsWith('${root}data/') ||
          (target.startsWith('package:') &&
              (!_flutterUi(target) ||
                  target == 'package:flutter/foundation.dart'));
    default:
      return true;
  }
}
