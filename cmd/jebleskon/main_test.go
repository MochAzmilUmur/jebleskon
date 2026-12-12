package main

import (
	"path/filepath"
	"reflect"
	"testing"
)

func TestSplitFiles(t *testing.T) {
	got := splitFiles("a.pdf, b.pdf,,c.pdf ")
	want := []string{"a.pdf", "b.pdf", "c.pdf"}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("splitFiles = %v, want %v", got, want)
	}
}

func TestConvertDest(t *testing.T) {
	cases := []struct{ file, out, want string }{
		{"doc.docx", "", "doc.pdf"},
		{"doc.PDF", "", "doc.docx"},
		{"doc.pdf", "custom.docx", "custom.docx"},
		{filepath.Join("dir", "a.odt"), "", filepath.Join("dir", "a.pdf")},
	}
	for _, c := range cases {
		if got := convertDest(c.file, c.out); got != c.want {
			t.Errorf("convertDest(%q, %q) = %q, want %q", c.file, c.out, got, c.want)
		}
	}
}

func TestWithSuffix(t *testing.T) {
	if got := withSuffix("big.pdf", "_compressed", ".pdf"); got != "big_compressed.pdf" {
		t.Fatalf("withSuffix = %q", got)
	}
}
