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

Iterable<String> _directiveTargets(
  String source, {
  bool exportsOnly = false,
}) sync* {
  final unit = parseString(content: source, throwIfDiagnostics: false).unit;
  for (final directive in unit.directives.whereType<UriBasedDirective>()) {
    if (!exportsOnly || directive is ExportDirective) {
      yield* _targetsOf(directive);
    }
  }
}

Iterable<String> _targetsOf(UriBasedDirective directive) => [
  directive.uri.stringValue,
  if (directive is NamespaceDirective)
    ...directive.configurations.map((config) => config.uri.stringValue),
].whereType<String>();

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
  bool usesApi(String source, {bool exportsOnly = false}) => _directiveTargets(
    source,
    exportsOnly: exportsOnly,
  ).any((target) => target.startsWith('package:openapi/'));
  final using = {
    for (final MapEntry(key: path, value: source) in sources.entries)
      if (!path.split('/').contains('data') && usesApi(source)) path,
  };
  return [
    for (final MapEntry(key: path, value: source) in sources.entries)
      if (usesApi(source, exportsOnly: true))
        '$path exports package:openapi. Export app models instead.',
    for (final path in using.difference(legacyPaths))
      '$path uses package:openapi. Convert generated types to app models in a data folder.',
    for (final path in legacyPaths.difference(using))
      '$path no longer uses package:openapi. Remove it from the legacy list.',
  ];
}

const failureOutputPath = 'lib/app/failure_reporting.dart';

List<String> consoleOutputViolations(String path, String source) {
  if (path == failureOutputPath) return const [];
  final result = parseString(content: source, throwIfDiagnostics: false);
  final visitor = _ConsoleOutputVisitor();
  result.unit.accept(visitor);
  const advice =
      'writes to the console. Report a failure with reportFailure from '
      'lib/core/diagnostics/failure_reporter.dart and delete other output.';
  return [
    for (final offset in visitor.offsets)
      '$path:${result.lineInfo.getLocation(offset).lineNumber} $advice',
  ];
}

class _ConsoleOutputVisitor extends RecursiveAstVisitor<void> {
  final offsets = <int>[];

  void _checkDirective(NamespaceDirective node) {
    if (_targetsOf(
      node,
    ).any((it) => it == 'dart:developer' || it.startsWith('package:logger/'))) {
      offsets.add(node.offset);
    }
  }

  @override
  void visitImportDirective(ImportDirective node) {
    _checkDirective(node);
    super.visitImportDirective(node);
  }

  @override
  void visitExportDirective(ExportDirective node) {
    _checkDirective(node);
    super.visitExportDirective(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (const {
      'console',
      'print',
      'debugPrint',
      'debugPrintStack',
      'debugPrintSynchronously',
      'debugPrintThrottled',
      'dumpErrorToConsole',
      'presentError',
      'stderr',
      'stdout',
    }.contains(node.name)) {
      offsets.add(node.offset);
    }
    super.visitSimpleIdentifier(node);
  }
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
    for (final node in visitor.silentNodes)
      '$path:${result.lineInfo.getLocation(node.offset).lineNumber} $advice',
  ];
}

class _SilentCatchVisitor extends RecursiveAstVisitor<void> {
  _SilentCatchVisitor(this._source);

  static final _reasonedException = RegExp(r'// ignore: silent_catch, \S');

  final String _source;
  final silentNodes = <AstNode>[];

  void _check(Block block) {
    final isSilent = block.statements.every(
      (it) =>
          it is EmptyStatement ||
          it is ContinueStatement ||
          it is BreakStatement ||
          it is ReturnStatement &&
              (it.expression == null || it.expression is NullLiteral),
    );
    final text = _source.substring(block.offset, block.end);
    if (isSilent && !_reasonedException.hasMatch(text)) silentNodes.add(block);
  }

  void _checkHandler(Expression handler) {
    if (handler is! FunctionExpression) return;
    switch (handler.body) {
      case BlockFunctionBody(:final block):
        _check(block);
      case ExpressionFunctionBody(expression: NullLiteral()) && final body:
        silentNodes.add(body);
      default:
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
    if (const {
      'catchError',
      'handleError',
      'onError',
    }.contains(node.methodName.name)) {
      if (node.argumentList.arguments.firstOrNull case final Expression first) {
        _checkHandler(first);
      }
    }
    if (node.methodName.name == 'ignore' &&
        node.realTarget != null &&
        node.argumentList.arguments.isEmpty) {
      silentNodes.add(node);
    }
    if (node.methodName.name == 'runZonedGuarded') {
      if (node.argumentList.arguments.elementAtOrNull(1)
          case final Expression handler) {
        _checkHandler(handler);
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
