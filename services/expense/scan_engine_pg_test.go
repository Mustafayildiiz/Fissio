package main

import (
	"bytes"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"testing"

	"fissio/expense/internal/scan"
)

// Uctan uca: v1.0.0 istemcisinin engine=custom taramasi (form alani, sorgu ya da baslik) 502 yerine sonuc doner.
func TestPGScanCustomEngineFromOldClient(t *testing.T) {
	e := newXEnv(t)
	ocr := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.FormValue("engine") != "paddleocr" {
			w.WriteHeader(http.StatusNotImplemented) // Python stub'inin custom yaniti
			return
		}
		w.Write([]byte(`{"raw_text":"MARKET\nEKMEK 10,00\nTOPLAM 10,00","engine":"paddleocr"}`))
	}))
	defer ocr.Close()
	e.h.ocrFactory = scan.NewOcrEngineFactory("", ocr.URL)

	for _, tc := range []struct{ name, form, query, header string }{
		{name: "form", form: "custom"},
		{name: "form takma ad", form: "fissio_custom"},
		{name: "sorgu", query: "?engine=custom"},
		{name: "baslik", header: "custom"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var body bytes.Buffer
			mw := multipart.NewWriter(&body)
			if tc.form != "" {
				_ = mw.WriteField("engine", tc.form)
			}
			fw, _ := mw.CreateFormFile("file", "receipt.jpg")
			_, _ = fw.Write([]byte{1, 2, 3})
			mw.Close()
			req := httptest.NewRequest(http.MethodPost, "/receipts/scan"+tc.query, &body)
			req.Header.Set("Content-Type", mw.FormDataContentType())
			req.Header.Set("Authorization", "Bearer "+e.token(1))
			if tc.header != "" {
				req.Header.Set("X-OCR-Engine", tc.header)
			}
			w := httptest.NewRecorder()
			e.r.ServeHTTP(w, req)
			var out struct {
				Ocr    struct{ Engine string }
				Parsed struct{ Amount float64 }
			}
			_ = json.Unmarshal(w.Body.Bytes(), &out)
			if w.Code != http.StatusOK || out.Ocr.Engine != "paddleocr" || out.Parsed.Amount != 10 {
				t.Fatalf("code=%d body=%s", w.Code, w.Body.String())
			}
		})
	}
}
