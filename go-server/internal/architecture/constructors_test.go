package architecture

import (
	"go/ast"
	"go/parser"
	"go/token"
	"io/fs"
	"path/filepath"
	"strings"
	"testing"
)

func TestConstructorsRequireEveryDependency(t *testing.T) {
	files := token.NewFileSet()
	checked := 0
	err := filepath.WalkDir("../..", func(path string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if entry.IsDir() && entry.Name() == "gen" {
			return filepath.SkipDir
		}
		if entry.IsDir() || !strings.HasSuffix(path, ".go") || strings.HasSuffix(path, "_test.go") {
			return nil
		}
		file, err := parser.ParseFile(files, path, nil, 0)
		if err != nil {
			return err
		}
		for _, declaration := range file.Decls {
			function, ok := declaration.(*ast.FuncDecl)
			if !ok || function.Recv != nil || !strings.HasPrefix(function.Name.Name, "New") {
				continue
			}
			checked++
			parameters := function.Type.Params.List
			if len(parameters) == 0 {
				continue
			}
			if _, variadic := parameters[len(parameters)-1].Type.(*ast.Ellipsis); variadic {
				t.Errorf("%s: %s takes an optional dependency. Make it a required parameter so the production wiring cannot forget it", files.Position(function.Pos()), function.Name.Name)
			}
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if checked == 0 {
		t.Fatal("found no constructors to check")
	}
}
