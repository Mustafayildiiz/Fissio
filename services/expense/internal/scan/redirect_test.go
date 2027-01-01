package scan

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"
)

// v1.0.0 istemcisi engine=custom gonderir: OCR servisinin custom icin verdigi 501'e hic ulasilmamali.
func TestScanWithCustomEngineUsesPaddle(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.FormValue("engine") != "paddleocr" || r.Header.Get("X-OCR-Engine") != "paddleocr" {
			w.WriteHeader(http.StatusNotImplemented)
			return
		}
		w.Write([]byte(`{"raw_text":"TOPLAM 10,00","engine":"paddleocr"}`))
	}))
	defer srv.Close()

	eng, err := NewOcrEngineFactory("", srv.URL).Resolve("custom")
	if err != nil {
		t.Fatal(err)
	}
	agg, failed, _ := Assemble(Run(context.Background(), eng, [][]byte{{1}}))
	if len(failed) != 0 || agg.Engine != "paddleocr" || agg.RawText != "TOPLAM 10,00" {
		t.Fatalf("failed=%v agg=%+v", failed, agg)
	}
}
