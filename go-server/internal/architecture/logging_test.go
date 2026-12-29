package architecture

import (
	"bytes"
	"encoding/json"
	"errors"
	"go/ast"
	"go/importer"
	"go/parser"
	"go/token"
	"go/types"
	"io"
	"maps"
	"os"
	"os/exec"
	pathpkg "path"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

const (
	modulePath     = "github.com/lrprojects/monaserver"
	safeLogPackage = modulePath + "/internal/safelog"
)

var allowedLogStrings = map[string]string{
	"cmd/server.main addr":                 "the configured port",
	"cmd/server.serveAdmin addr":           "the configured admin address",
	"cmd/server.ensureObjectBucket bucket": "the configured bucket name",
	"internal/config.Load variable.Name()": "the name of an environment variable, not its value",
	"internal/jobs.Run job.Kind":           "the worker claims only kinds that the server registered",
}

type listedPackage struct {
	ImportPath string
	Dir        string
	Export     string
	GoFiles    []string
}

func TestLogsReceiveOnlySafeValues(t *testing.T) {
	packages := listPackages(t)
	files := token.NewFileSet()
	found := map[string]token.Pos{}
	for path, listed := range packages {
		if path == safeLogPackage || !strings.HasPrefix(path, modulePath+"/") || strings.HasPrefix(path, modulePath+"/internal/gen/") {
			continue
		}
		var parsed []*ast.File
		for _, name := range listed.GoFiles {
			file, err := parser.ParseFile(files, filepath.Join(listed.Dir, name), nil, 0)
			if err != nil {
				t.Fatal(err)
			}
			parsed = append(parsed, file)
		}
		maps.Copy(found, unprovenLogValues(t, files, packages, path, parsed))
	}
	for value, position := range found {
		if allowedLogStrings[value] == "" {
			t.Errorf("%s: %q may put a client value or a secret into the logs. Log through slog, and pass constants, numbers, booleans, times, "+
				"safelog.Err(err), safelog.Panic(value) or safelog.Request(ctx). Add other values to allowedLogStrings only with the reason why no client can set them",
				files.Position(position), value)
		}
	}
	for value := range allowedLogStrings {
		if _, used := found[value]; !used {
			t.Errorf("remove %q from allowedLogStrings, no code logs it", value)
		}
	}
}

func TestUnsafeLogValuesAreFound(t *testing.T) {
	packages := listPackages(t)
	for _, test := range []struct {
		statement string
		safe      bool
	}{
		{`slog.Error("failed", "err", err)`, false},
		{`slog.ErrorContext(r.Context(), "failed", "err", err.Error())`, false},
		{`slog.Warn("failed: " + err.Error())`, false},
		{`slog.Info("failed", "err", fmt.Sprintf("%v", err))`, false},
		{`slog.Default().With("err", err).Info("failed")`, false},
		{`slog.Default().Error("failed", slog.Any("err", err))`, false},
		{`slog.Error("failed", "value", recover())`, false},
		{`slog.Info("request", "path", r.URL.Path)`, false},
		{`slog.Info("request", "id", r.Header.Get("X-Request-Id"))`, false},
		{`_ = safelog.Message(err.Error())`, false},
		{`message := err.Error(); slog.Error("failed", "err", message)`, false},
		{`user := struct{ Email string }{}; slog.Info("signed in", "user", user.Email)`, false},
		{`user := struct{ Email string }{}; slog.Info("signed in", "user", user)`, false},
		{`id := [16]byte{}; slog.Info("signed in", "user", id)`, false},
		{`attributes := []any{"err", err}; slog.Error("failed", attributes...)`, false},
		{`slog.LogAttrs(r.Context(), slog.LevelInfo, "failed", slog.Attr{Key: err.Error()})`, false},
		{`slog.Error("failed", safelog.Err(err).Value.String())`, false},
		{`write := slog.Error; write("failed", "err", err.Error())`, false},
		{`write := slog.Default().Error; write("failed", "err", err.Error())`, false},
		{`log.Printf("failed: %v", err)`, false},
		{`log.New(io.Discard, "", 0)`, false},
		{`fmt.Println("failed")`, false},
		{`fmt.Printf("failed: %v", err)`, false},
		{`fmt.Fprintln(os.Stderr, err)`, false},
		{`output := os.Stdout; fmt.Fprint(output, err)`, false},
		{`slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil))); fmt.Fprintln(os.Stdout, err)`, false},
		{`slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil)))`, true},
		{`println(err.Error())`, false},
		{`debug.PrintStack()`, false},
		{`type text = safelog.Message; _ = text(err.Error())`, false},
		{`chi.NewRouter().Use(middleware.Logger)`, false},
		{`chi.NewRouter().Use(middleware.Recoverer)`, false},
		{`chi.NewRouter().Use(middleware.RequestID)`, false},
		{`chi.NewRouter().Use(middleware.RealIP)`, true},
		{`step := safelog.Message("config"); slog.Error("failed", "step", step)`, true},
		{`fmt.Fprint(io.Discard, err)`, true},
		{`_ = fmt.Sprintf("%v", err)`, true},
		{`slog.Info("done", "count", len(r.Header), "ok", err == nil, "took", time.Second, "at", time.Now())`, true},
		{`slog.Info("done", slog.Int("count", len(r.Header)))`, true},
		{`slog.ErrorContext(r.Context(), "failed", safelog.Request(r.Context()), "status", 500, safelog.Err(err))`, true},
		{`slog.Error("failed", safelog.Panic(recover()))`, true},
		{`_ = safelog.Message("DATABASE_URL is required")`, true},
	} {
		files := token.NewFileSet()
		source := "package sample\nimport \"net/http\"\n"
		for _, imported := range []string{"fmt", "github.com/go-chi/chi/v5/middleware", "io", "log", "log/slog", "os", "runtime/debug", "time", safeLogPackage} {
			if regexp.MustCompile(`\b` + pathpkg.Base(imported) + `\.`).MatchString(test.statement) {
				source += "import \"" + imported + "\"\n"
			}
		}
		if strings.Contains(test.statement, "chi.") {
			source += "import \"github.com/go-chi/chi/v5\"\n"
		}
		source += `func sample(r *http.Request, err error) { ` + test.statement + ` }`
		file, err := parser.ParseFile(files, "sample.go", source, 0)
		if err != nil {
			t.Fatal(err)
		}
		found := unprovenLogValues(t, files, packages, "sample", []*ast.File{file})
		if (len(found) == 0) != test.safe {
			t.Errorf("%s: found = %v, want safe = %t", test.statement, found, test.safe)
		}
	}
}

func listPackages(t *testing.T) map[string]listedPackage {
	t.Helper()
	command := exec.Command("go", "list", "-export", "-deps", "-json=ImportPath,Dir,Export,GoFiles", "./...")
	command.Dir = "../.."
	command.Stderr = os.Stderr
	output, err := command.Output()
	if err != nil {
		t.Fatalf("list packages: %v", err)
	}
	packages := map[string]listedPackage{}
	decoder := json.NewDecoder(bytes.NewReader(output))
	for {
		var listed listedPackage
		if err := decoder.Decode(&listed); errors.Is(err, io.EOF) {
			return packages
		} else if err != nil {
			t.Fatal(err)
		}
		packages[listed.ImportPath] = listed
	}
}

func unprovenLogValues(t *testing.T, files *token.FileSet, packages map[string]listedPackage, path string, parsed []*ast.File) map[string]token.Pos {
	t.Helper()
	info := &types.Info{Types: map[ast.Expr]types.TypeAndValue{}, Uses: map[*ast.Ident]types.Object{}}
	config := types.Config{Importer: importer.ForCompiler(files, "gc", func(path string) (io.ReadCloser, error) {
		return os.Open(packages[path].Export)
	})}
	if _, err := config.Check(path, files, parsed, info); err != nil {
		t.Fatal(err)
	}
	found := map[string]token.Pos{}
	for _, file := range parsed {
		for _, declaration := range file.Decls {
			scope := strings.TrimPrefix(path, modulePath+"/")
			if function, ok := declaration.(*ast.FuncDecl); ok {
				scope += "." + function.Name.Name
			}
			report := func(expression ast.Expr) {
				found[scope+" "+types.ExprString(expression)] = expression.Pos()
			}
			called := map[ast.Expr]bool{}
			destination := map[ast.Expr]bool{}
			ast.Inspect(declaration, func(node ast.Node) bool {
				switch node := node.(type) {
				case *ast.SelectorExpr:
					called[node.Sel] = true
					if (!destination[node] && isCompetingSink(info.Uses[node.Sel])) || (!called[node] && !info.Types[node].IsType() && takesLogValues(info, node)) {
						report(node)
					}
				case *ast.Ident:
					if !called[node] && (isCompetingSink(info.Uses[node]) || (!info.Types[node].IsType() && takesLogValues(info, node))) {
						report(node)
					}
				case *ast.CallExpr:
					called[node.Fun] = true
					if opensHandler(info, node.Fun) {
						destination[node.Args[0]] = true
					}
					if name, ok := node.Fun.(*ast.Ident); ok && isCompetingSink(info.Uses[name]) {
						report(node)
					}
					if !takesLogValues(info, node.Fun) {
						return true
					}
					for _, argument := range node.Args {
						if !isSafeLogValue(info, argument) {
							report(argument)
						}
					}
				}
				return true
			})
		}
	}
	return found
}

func isCompetingSink(object types.Object) bool {
	if builtin, ok := object.(*types.Builtin); ok {
		return builtin.Name() == "print" || builtin.Name() == "println"
	}
	if object == nil || object.Pkg() == nil {
		return false
	}
	name := object.Name()
	switch object.Pkg().Path() {
	case "log":
		return true
	case "fmt":
		return strings.HasPrefix(name, "Print")
	case "os":
		return name == "Stdout" || name == "Stderr"
	case "github.com/go-chi/chi/v5/middleware":
		return name == "Logger" || name == "Recoverer" || name == "RequestID" || name == "RequestLogger"
	case "runtime/debug":
		return name == "PrintStack"
	default:
		return false
	}
}

func takesLogValues(info *types.Info, function ast.Expr) bool {
	if info.Types[function].IsType() {
		return isSafeMessage(info.Types[function].Type)
	}
	name := calledName(function)
	if name == nil || packagePath(info, name) != "log/slog" {
		return false
	}
	if _, ok := info.Uses[name].(*types.Func); !ok {
		return false
	}
	switch name.Name {
	case "New", "NewJSONHandler", "NewTextHandler", "SetDefault":
		return false
	}
	return true
}

func opensHandler(info *types.Info, function ast.Expr) bool {
	name := calledName(function)
	return name != nil && packagePath(info, name) == "log/slog" && (name.Name == "NewJSONHandler" || name.Name == "NewTextHandler")
}

func isSafeMessage(value types.Type) bool {
	return types.Unalias(value).String() == safeLogPackage+".Message"
}

func calledName(function ast.Expr) *ast.Ident {
	switch function := function.(type) {
	case *ast.Ident:
		return function
	case *ast.SelectorExpr:
		return function.Sel
	default:
		return nil
	}
}

func isSafeLogValue(info *types.Info, argument ast.Expr) bool {
	value := info.Types[argument]
	if value.Value != nil || value.IsNil() || isSafeMessage(value.Type) {
		return true
	}
	if basic, ok := value.Type.Underlying().(*types.Basic); ok {
		return basic.Info()&(types.IsNumeric|types.IsBoolean) != 0
	}
	switch value.Type.String() {
	case "context.Context", "time.Time":
		return true
	case "log/slog.Attr":
		call, ok := argument.(*ast.CallExpr)
		if !ok {
			return false
		}
		name := calledName(call.Fun)
		return name != nil && (packagePath(info, name) == safeLogPackage || packagePath(info, name) == "log/slog")
	default:
		return false
	}
}

func packagePath(info *types.Info, name *ast.Ident) string {
	object := info.Uses[name]
	if object == nil || object.Pkg() == nil {
		return ""
	}
	return object.Pkg().Path()
}
