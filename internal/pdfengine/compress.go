package pdfengine

import (
	"context"
	"fmt"
	"os/exec"
)

// Compress shrinks a PDF with Ghostscript's /screen preset (72 dpi images),
// which is the smallest of the built-in presets. It needs Ghostscript on PATH
// (`gs` on Linux, `gswin64c`/`gswin32c` on Windows).
func Compress(ctx context.Context, file, out string) error {
	gs, err := findGhostscript()
	if err != nil {
		return err
	}
	cmd := exec.CommandContext(ctx, gs,
		"-sDEVICE=pdfwrite",
		"-dCompatibilityLevel=1.4",
		"-dPDFSETTINGS=/screen",
		"-dNOPAUSE", "-dQUIET", "-dBATCH",
		"-sOutputFile="+out,
		file,
	)
	if msg, err := cmd.CombinedOutput(); err != nil {
		return fmt.Errorf("ghostscript: %w: %s", err, msg)
	}
	return nil
}

// findGhostscript locates Ghostscript under any of its platform names.
func findGhostscript() (string, error) {
	for _, name := range []string{"gs", "gswin64c", "gswin32c"} {
		if p, err := exec.LookPath(name); err == nil {
			return p, nil
		}
	}
	return "", fmt.Errorf("ghostscript (gs/gswin64c) not found on PATH")
}
