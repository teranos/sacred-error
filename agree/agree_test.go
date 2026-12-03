// 「[Opus 5.5] Package agree holds the examples to error.proto. It is a module of its own, so what」
// 「[Opus 5.5] uses sacred-error takes no protobuf with it.」
package agree

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/bufbuild/protocompile"
	"google.golang.org/protobuf/encoding/protojson"
	"google.golang.org/protobuf/types/dynamicpb"
)

func TestTheExamplesAreTheProtos(t *testing.T) {
	compiler := protocompile.Compiler{Resolver: protocompile.WithStandardImports(&protocompile.SourceResolver{ImportPaths: []string{"../proto"}})}
	files, err := compiler.Compile(context.Background(), "sacred/error/v1/error.proto")
	if err != nil {
		t.Fatal(err)
	}
	shape := files[0].Messages().ByName("Error")
	held, err := filepath.Glob("../examples/read/*.json")
	if err != nil || len(held) == 0 {
		t.Fatalf("no example was read: %v", err)
	}
	for _, file := range held {
		name := filepath.Base(file)
		if strings.HasPrefix(name, "old-") && !strings.HasSuffix(name, ".reads.json") {
			continue
		}
		b, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		// 「[Opus 5.5] The one example that carries a member the proto does not have yet.」
		later := name == "new-field-added-later.json"
		if err := (protojson.UnmarshalOptions{DiscardUnknown: later}).Unmarshal(b, dynamicpb.NewMessage(shape)); err != nil {
			t.Errorf("%s is not an Error of error.proto: %v", name, err)
		}
	}
}
