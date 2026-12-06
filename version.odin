// Role: Compiled-in release version and update feed constants.
// Wiring: Populated by build.sh release via -define flags from scripts/release_macos.py; read by update.odin, menu.odin, and main.odin.

package hw_herdr

UPDATE_VERSION :: #config(HW_UPDATE_VERSION, "")
UPDATE_FEED_URL :: #config(HW_UPDATE_FEED_URL, "")
UPDATE_TEAM_ID :: #config(HW_UPDATE_TEAM_ID, "")

when UPDATE_VERSION != "" {
	VERSION :: UPDATE_VERSION
} else {
	VERSION :: "dev"
}
