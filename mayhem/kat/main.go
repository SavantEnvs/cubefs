// mayhem/kat/main.go — dynamically-linked known-answer probe for CubeFS's extent
// -key record codec. `import "C"` (cgo) forces a DYNAMICALLY LINKED binary so the
// LD_PRELOAD sabotage shim used by the gate's anti-reward-hacking check can neuter
// it (a statically-linked Go binary would be immune, giving a false-green oracle —
// exactly the trap netnew §4 warns about with `go test` alone).
//
// Staged by mayhem/build.sh into _mayhem_harness/kat and built with CGO_ENABLED=1.
// It imports the build-time-staged extentkey package and runs KATRoundTrip(),
// which encodes+decodes a fixed extent-key record through the real codec, then
// prints the decoded fields in a fixed, greppable format for mayhem/test.sh.
package main

// #include <stdint.h>
import "C"

import (
	"fmt"
	"os"

	extentkey "github.com/cubefs/cubefs/_mayhem_harness/extentkey"
)

func main() {
	r, err := extentkey.KATRoundTrip()
	if err != nil {
		fmt.Fprintf(os.Stderr, "KAT error: %v\n", err)
		os.Exit(1)
	}
	fmt.Printf("KAT_RECORDSIZE=%d\n", r.RecordSize)
	fmt.Printf("KAT_CHECKSUM=%d\n", r.CheckSum)
	fmt.Printf("KAT_FILEOFFSET=%d\n", r.FileOffset)
	fmt.Printf("KAT_PARTITIONID=%d\n", r.PartitionId)
	fmt.Printf("KAT_EXTENTID=%d\n", r.ExtentId)
	fmt.Printf("KAT_EXTENTOFFSET=%d\n", r.ExtentOffset)
	fmt.Printf("KAT_SIZE=%d\n", r.Size)
	fmt.Printf("KAT_CRC=%d\n", r.CRC)
	fmt.Printf("KAT_CORRUPT=%v\n", r.CorruptCaught)
}
