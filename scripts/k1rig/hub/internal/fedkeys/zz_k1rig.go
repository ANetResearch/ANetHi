//go:build k1rig

package fedkeys

import "os"

// The K1 rig build (tag k1rig, never a release) takes one test federation
// public key from ANET_RIG_FEDKEY, so that two local hubs accept the rig's
// roster.
func init() {
	if k := os.Getenv("ANET_RIG_FEDKEY"); k != "" {
		compiled = append(compiled, k)
	}
}
