package db

import (
	"context"
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"testing"
)

var columnsMissingInProduction = map[string]string{
	"pins":   "image",
	"groups": "profile_image",
}

var completeStatement = regexp.MustCompile(`(?s)^\s*(-- name: [^\n]*\n)?\s*(SELECT|INSERT|UPDATE|DELETE|WITH)\b`)

func TestEveryQueryPreparesOnProductionSchema(t *testing.T) {
	dsn := os.Getenv("TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("TEST_DATABASE_URL not set; skipping integration test")
	}
	if err := RunMigrations(dsn); err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	pool, err := NewPool(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	tx, err := pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = tx.Rollback(ctx) }()
	for table, column := range columnsMissingInProduction {
		if _, err := tx.Exec(ctx, "ALTER TABLE "+table+" DROP COLUMN IF EXISTS "+column); err != nil {
			t.Fatal(err)
		}
	}

	statements := sqlStatements(t, "../gen/db/*.sql.go", "*.go")
	if len(statements) < 100 {
		t.Fatalf("found only %d SQL statements; the scan no longer matches the code", len(statements))
	}
	for position, statement := range statements {
		if _, err := tx.Exec(ctx, "SAVEPOINT query"); err != nil {
			t.Fatal(err)
		}
		if _, err := tx.Prepare(ctx, position, statement); err != nil {
			t.Errorf("%s fails on the production schema: %v. Select only columns every database has (see columnsMissingInProduction)", position, err)
		}
		if _, err := tx.Exec(ctx, "ROLLBACK TO SAVEPOINT query"); err != nil {
			t.Fatal(err)
		}
	}
}

func sqlStatements(t *testing.T, patterns ...string) map[string]string {
	t.Helper()
	statements := map[string]string{}
	files := token.NewFileSet()
	for _, pattern := range patterns {
		paths, err := filepath.Glob(pattern)
		if err != nil {
			t.Fatal(err)
		}
		for _, path := range paths {
			if matched, _ := filepath.Match("*_test.go", filepath.Base(path)); matched {
				continue
			}
			file, err := parser.ParseFile(files, path, nil, 0)
			if err != nil {
				t.Fatal(err)
			}
			ast.Inspect(file, func(node ast.Node) bool {
				if expression, ok := node.(*ast.BinaryExpr); ok && expression.Op == token.ADD {
					return false
				}
				literal, ok := node.(*ast.BasicLit)
				if !ok || literal.Kind != token.STRING {
					return true
				}
				value, err := strconv.Unquote(literal.Value)
				if err == nil && completeStatement.MatchString(value) {
					statements[files.Position(literal.Pos()).String()] = value
				}
				return true
			})
		}
	}
	return statements
}
