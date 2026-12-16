//go:build wasip1

package traffic

// modernc.org/sqlite has no WebAssembly port (its libc excludes wasip1), so the
// WASI/WASIX build (Wasmer Edge, see docs/wasmer.md) uses ncruces/go-sqlite3,
// which ships SQLite translated to Go. Build with -tags sqlite3_dotlk: WASI has
// no POSIX advisory locks, and dot-file locking is what lets WAL mode (set in
// the DSN below) open at all. The driver accepts the same _pragma DSN
// parameters as modernc. Its default build has no FTS5, which initIndex
// already treats as optional (t.fts stays false; search falls back to LIKE).
import _ "github.com/ncruces/go-sqlite3/driver"

const sqliteDriver = "sqlite3"
