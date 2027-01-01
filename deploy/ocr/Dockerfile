# OCR modelleri imaja gömülür: sunucu ilk açılışta indirmesin.
FROM fissio-srv-ocr-base:latest
RUN python -c "from ocr.factory import get_ocr_engine; get_ocr_engine().load()"
