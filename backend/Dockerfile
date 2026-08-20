FROM python:3.12-slim

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . .

# Cloud Run은 PORT 환경변수를 제공
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8080"]
