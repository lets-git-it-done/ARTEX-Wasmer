package config

import (
	"path/filepath"
	"strings"
	"testing"
)

func clearWasmerDBEnv(t *testing.T) {
	t.Helper()
	clearPGComponentEnv(t)
	t.Setenv("ARTEX_PG_DSN", "")
	t.Setenv("ARTEX_CONFIG", filepath.Join(t.TempDir(), "nope.json"))
	for _, k := range []string{"ARTEX_PG_WASMER_DB", "DB_HOST", "DB_PORT", "DB_NAME", "DB_USERNAME", "DB_PASSWORD"} {
		t.Setenv(k, "")
	}
}

func TestPostgresDSNWasmerManagedDatabase(t *testing.T) {
	clearWasmerDBEnv(t)
	t.Setenv("DB_HOST", "db.wasmer.internal")
	t.Setenv("DB_PORT", "5433")
	t.Setenv("DB_NAME", "artex")
	t.Setenv("DB_USERNAME", "u")
	t.Setenv("DB_PASSWORD", "p@ss/word")

	// Without the opt-in the generic DB_* names are ignored.
	if got, _, err := PostgresDSN(); err == nil {
		t.Fatalf("DB_* without ARTEX_PG_WASMER_DB=1 must not configure the database, got %q", got)
	}

	t.Setenv("ARTEX_PG_WASMER_DB", "1")
	got, source, err := PostgresDSN()
	if err != nil {
		t.Fatal(err)
	}
	want := "postgres://u:p%40ss%2Fword@db.wasmer.internal:5433/artex?sslmode=require"
	if got != want {
		t.Fatalf("got %q want %q", got, want)
	}
	if !strings.Contains(source, "Wasmer") {
		t.Fatalf("source %q", source)
	}

	// ARTEX_PG_* still wins over the Wasmer variables.
	t.Setenv("ARTEX_PG_HOST", "explicit")
	if got, _, err := PostgresDSN(); err != nil || !strings.Contains(got, "@explicit:") && !strings.Contains(got, "//explicit:") {
		t.Fatalf("ARTEX_PG_HOST should win, got %q err %v", got, err)
	}
}

func TestPostgresDSNWasmerManagedDatabaseMissingHost(t *testing.T) {
	clearWasmerDBEnv(t)
	t.Setenv("ARTEX_PG_WASMER_DB", "1")
	if _, _, err := PostgresDSN(); err == nil || !strings.Contains(err.Error(), "DB_HOST") {
		t.Fatalf("want a DB_HOST error, got %v", err)
	}
	t.Setenv("DB_HOST", "h")
	t.Setenv("DB_PORT", "nope")
	if _, _, err := PostgresDSN(); err == nil || !strings.Contains(err.Error(), "DB_PORT") {
		t.Fatalf("want a DB_PORT error, got %v", err)
	}
}
