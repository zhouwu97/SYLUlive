// Run with the repository's TypeScript dependency. TSV output is per catalog entry.
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require('typescript');
const root = path.resolve(__dirname, '../assets');
const catalog = JSON.parse(fs.readFileSync(path.join(root, 'schools.json'), 'utf8'));
const filename = entry => path.join(root, 'adapters', entry.script);
const bridge = fs.readFileSync(path.join(root, 'adapters/bridge.js'), 'utf8');
const files = [...new Set(catalog.map(filename))];
const options = {allowJs: true, noLib: true, noResolve: true, types: [],
  moduleDetection: ts.ModuleDetectionKind.Force, target: ts.ScriptTarget.Latest};
const program = ts.createProgram(files, options);
const checker = program.getTypeChecker();
const roots = new Set(['shiguangBridgePromise', 'AndroidBridgePromise', 'shiguangBridge', 'AndroidBridge']);
const methods = new Set(['showAlert', 'showPrompt', 'showSingleSelection', 'saveImportedCourses',
  'saveCourseConfig', 'savePresetTimeSlots', 'saveComboSchedule', 'showToast', 'notifyTaskCompletion']);
const sorted = items => [...items].sort().join(',') || '—';
function unwrap(node) {
  while (ts.isParenthesizedExpression(node)) node = node.expression;
  return node;
}
function asyncFunction(node) {
  const callee = unwrap(node);
  const declarations = checker.getSymbolAtLocation(callee)?.declarations || [];
  return [callee, ...declarations, ...declarations.map(d => d.initializer)].some(
    d => d?.modifiers?.some(m => m.kind === ts.SyntaxKind.AsyncKeyword));
}
function inspect(file) {
  const source = program.getSourceFile(file);
  const body = source.getFullText();
  new vm.Script(bridge.replace('__ORIGIN__', '"https://fixture.invalid"')
    .replace('__OPTIONS__', '{}').replace('__TOKEN__', '"audit"').replace('__ADAPTER__', () => body),
    {filename: file});
  const api = new Set(), globals = new Set(), members = new Set(), bindings = new Set();
  const dynamic = new Set();
  const exp = node => ts.isPropertyAccessExpression(node) || ts.isElementAccessExpression(node);
  const field = node => ts.isPropertyAccessExpression(node) ? node.name.text :
    ts.isStringLiteralLike(node.argumentExpression) ? node.argumentExpression.text : null;
  function bridgeRoot(node, seen = new Set()) {
    if (!node) return false;
    if (exp(node)) return roots.has(field(node));
    if (ts.isParenthesizedExpression(node)) return bridgeRoot(node.expression, seen);
    if (ts.isBinaryExpression(node) || ts.isConditionalExpression(node)) {
      return ts.isConditionalExpression(node)
        ? bridgeRoot(node.whenTrue, seen) || bridgeRoot(node.whenFalse, seen)
        : bridgeRoot(node.left, seen) || bridgeRoot(node.right, seen);
    }
    if (!ts.isIdentifier(node)) return false;
    if (roots.has(node.text)) return true;
    const symbol = checker.getSymbolAtLocation(node);
    if (!symbol || seen.has(symbol)) return false;
    seen.add(symbol);
    return (symbol.declarations || []).some(d => d.initializer && bridgeRoot(d.initializer, seen));
  }
  function visit(node) {
    if ((ts.isCallExpression(node) || ts.isNewExpression(node)) &&
        ['eval', 'Function'].includes(node.expression.getText(source))) {
      throw Error(file + ': school data must not be executed as JavaScript');
    }
    if (ts.isExpressionStatement(node)) {
      const expr = unwrap(node.expression);
      const call = ts.isVoidExpression(expr) ? unwrap(expr.expression) : expr;
      if (ts.isCallExpression(call)) {
        const callee = unwrap(call.expression);
        const name = exp(callee) ? field(callee) : callee.getText(source);
        const delayed = name === 'setTimeout' ? call.arguments[0] :
          name === 'addEventListener' ? call.arguments[1] : undefined;
        if (asyncFunction(callee) || ['then','catch','finally'].includes(name) || (delayed && asyncFunction(delayed))) {
          const line = source.getLineAndCharacterOfPosition(node.getStart(source)).line + 1;
          throw Error(file + ':' + line + ': return or await the capture operation');
        }
      }
    }
    if (ts.isIdentifier(node) || ts.isStringLiteralLike(node)) {
      // Includes literal dispatch tables and destructured or renamed methods.
      if (methods.has(node.text)) api.add(node.text);
      if (roots.has(node.text)) bindings.add(node.text);
    }
    if (ts.isIdentifier(node)) {
      const p = node.parent;
      const reference = ts.isShorthandPropertyAssignment(p) ||
        (!ts.isDeclarationName(node) && !(ts.isPropertyAccessExpression(p) && p.name === node) &&
        !(ts.isBindingElement(p) && p.propertyName === node));
      if (reference) {
        const symbol = ts.isShorthandPropertyAssignment(p) ? checker.getShorthandAssignmentValueSymbol(p)
          : checker.getSymbolAtLocation(node);
        if (!symbol?.declarations?.length || node.text === 'window' || node.text === 'globalThis') globals.add(node.text);
      }
    }
    if (exp(node)) {
      const name = field(node);
      if (['window','globalThis'].includes(node.expression.getText(source))) {
        members.add(name ?? '[' + node.argumentExpression.getText(source) + ']');
      }
      if (bridgeRoot(node.expression)) {
        if (name) api.add(name);
        else dynamic.add(node.argumentExpression.getText(source));
      }
    }
    ts.forEachChild(node, visit);
  }
  visit(source);
  for (const method of api) if (!methods.has(method)) throw Error(file + ' missing API: ' + method);
  return [sorted(bindings), sorted(api), sorted(globals), sorted(members), sorted(dynamic)];
}
const audit = new Map(files.map(file => [file, inspect(file)]));
process.stdout.write('id\tsource\tupstreamPath\tscript\tbridgeObjects\tbridgeMethods\tfreeGlobals\twindowMembers\tdynamicBridgeKeys\n');
for (const entry of catalog) {
  process.stdout.write([entry.id, entry.source, entry.path, entry.script, ...audit.get(filename(entry))].join('\t') + '\n');
}
