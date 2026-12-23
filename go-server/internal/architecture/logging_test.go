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
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

const (
	modulePath     = "github.com/lrprojects/monaserver"
	safeLogPackage = modulePath + "/internal/safelog"
)

type listedPackage struct {
	ImportPath string
	Dir        string
	Export     string
	GoFiles    []string
}

func TestLogsNeverReceiveRawErrorsOrRequests(t *testing.T) {
	packages := listPackages(t)
	files := token.NewFileSet()
	checked := 0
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
		calls, problems := unsafeLogArguments(t, files, packages, path, parsed)
		checked += calls
		for _, problem := range problems {
			t.Error(problem)
		}
	}
	if checked == 0 {
		t.Fatal("found no log calls to check")
	}
}

func TestUnsafeLogArgumentsAreFound(t *testing.T) {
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
		{`slog.ErrorContext(r.Context(), "failed", safelog.Request(r.Context()), "status", 500, safelog.Err(err))`, true},
		{`slog.Error("failed", safelog.Panic(recover()))`, true},
		{`_ = safelog.Message("DATABASE_URL is required")`, true},
	} {
		files := token.NewFileSet()
		source := `package sample
import ("fmt"; "log/slog"; "net/http"; "` + safeLogPackage + `")
var _ = fmt.Sprint
var _ = slog.Default
var _ = safelog.Err
func sample(r *http.Request, err error) { ` + test.statement + ` }`
		file, err := parser.ParseFile(files, "sample.go", source, 0)
		if err != nil {
			t.Fatal(err)
		}
		_, problems := unsafeLogArguments(t, files, packages, "sample", []*ast.File{file})
		if (len(problems) == 0) != test.safe {
			t.Errorf("%s: problems = %v, want safe = %t", test.statement, problems, test.safe)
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

func unsafeLogArguments(t *testing.T, files *token.FileSet, packages map[string]listedPackage, path string, parsed []*ast.File) (int, []string) {
	t.Helper()
	info := &types.Info{Types: map[ast.Expr]types.TypeAndValue{}, Uses: map[*ast.Ident]types.Object{}}
	config := types.Config{Importer: importer.ForCompiler(files, "gc", func(path string) (io.ReadCloser, error) {
		return os.Open(packages[path].Export)
	})}
	if _, err := config.Check(path, files, parsed, info); err != nil {
		t.Fatal(err)
	}
	calls := 0
	var problems []string
	for _, file := range parsed {
		ast.Inspect(file, func(node ast.Node) bool {
			call, ok := node.(*ast.CallExpr)
			if !ok {
				return true
			}
			switch calledPackage(info, call) {
			case "log/slog":
				calls++
				for _, argument := range call.Args {
					if unsafe := unsafeExpression(info, argument); unsafe != nil {
						problems = append(problems, files.Position(unsafe.Pos()).String()+
							": this log call can receive a secret from an error or a request. Pass safelog.Err(err), safelog.Panic(value) or safelog.Request(ctx) instead")
						return false
					}
				}
			case safeLogPackage:
				if called := info.Types[call.Fun]; called.IsType() {
					if _, literal := call.Args[0].(*ast.BasicLit); !literal {
						problems = append(problems, files.Position(call.Pos()).String()+
							": safelog.Message is logged as it is. Give it a constant text, or return another error and log it with safelog.Err")
					}
				}
			}
			return true
		})
	}
	return calls, problems
}

func calledPackage(info *types.Info, call *ast.CallExpr) string {
	selector, ok := call.Fun.(*ast.SelectorExpr)
	if !ok {
		return ""
	}
	object := info.Uses[selector.Sel]
	if object == nil || object.Pkg() == nil {
		return ""
	}
	return object.Pkg().Path()
}

func unsafeExpression(info *types.Info, argument ast.Expr) ast.Expr {
	errorInterface := types.Universe.Lookup("error").Type().Underlying().(*types.Interface)
	var found ast.Expr
	ast.Inspect(argument, func(node ast.Node) bool {
		if found != nil {
			return false
		}
		if call, ok := node.(*ast.CallExpr); ok {
			if calledPackage(info, call) == safeLogPackage {
				return false
			}
			if method, ok := call.Fun.(*ast.SelectorExpr); ok && method.Sel.Name == "Context" {
				return false
			}
		}
		expression, ok := node.(ast.Expr)
		if !ok {
			return true
		}
		value := info.Types[expression]
		if !value.IsValue() || value.IsNil() {
			return true
		}
		dynamic, isInterface := value.Type.Underlying().(*types.Interface)
		if types.Implements(value.Type, errorInterface) || (isInterface && dynamic.Empty()) ||
			value.Type.String() == "*net/http.Request" {
			found = expression
		}
		return found == nil
	})
	return found
}
