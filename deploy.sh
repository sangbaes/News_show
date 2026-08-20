#!/bin/bash
# Cloud Run 배포 스크립트

set -e

PROJECT_ID="YOUR_GCP_PROJECT_ID"
REGION="asia-northeast3"  # 서울
SERVICE_NAME="news-briefing-api"
API_KEY="your-secret-api-key"

echo "🚀 Cloud Run 배포 시작..."

# 1. 프로젝트 설정
gcloud config set project $PROJECT_ID

# 2. Cloud Run 배포
cd backend
gcloud run deploy $SERVICE_NAME \
  --source . \
  --region $REGION \
  --platform managed \
  --allow-unauthenticated \
  --set-env-vars "GCP_PROJECT_ID=$PROJECT_ID,API_KEY=$API_KEY" \
  --memory 256Mi \
  --min-instances 0 \
  --max-instances 3

# 3. URL 확인
SERVICE_URL=$(gcloud run services describe $SERVICE_NAME \
  --region $REGION \
  --format "value(status.url)")

echo ""
echo "✅ 배포 완료!"
echo "📍 API URL: $SERVICE_URL"
echo ""
echo "다음 단계:"
echo "  1. worker/config.yaml의 api.base_url을 위 URL로 변경"
echo "  2. iOS 앱의 APIClient.swift에서 baseURL 변경"
echo "  3. 헬스체크: curl $SERVICE_URL/health"
