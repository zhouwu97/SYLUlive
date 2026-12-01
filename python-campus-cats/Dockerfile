FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt 'onnxruntime>=1.20,<2' 'opencv-python-headless>=4.10,<6'
COPY *.py schema.sql ./
COPY migrations/ ./migrations/
COPY models/ ./models/
RUN python install_models.py
ENV CAMPUSCATS_DATA_DIR=/data PYTHONDONTWRITEBYTECODE=1
RUN mkdir /data && chown 10001:10001 /data
USER 10001:10001
CMD ["gunicorn", "--bind", "0.0.0.0:8096", "--workers", "1", "--threads", "6", "--timeout", "110", "service:create_from_env()"]
