//go:build !wasip1

package traffic

import _ "modernc.org/sqlite"

// sqliteDriver is the database/sql driver name of the traffic index.
// modernc.org/sqlite (pure Go, no cgo) on every native platform.
const sqliteDriver = "sqlite"
