# OCR modelleri imaja gömülür: sunucu ilk açılışta indirmesin.
# TABAN: services/ocr'dan derlenen imaj (deploy/derle.sh verir).
ARG TABAN
FROM ${TABAN}
RUN python -c "from ocr.factory import get_ocr_engine; get_ocr_engine().load()"
