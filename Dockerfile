# Bước 1: Build các file tĩnh của Next.js (Frontend)
# Sử dụng Node.js phiên bản 22 trên nền Alpine Linux (rất nhẹ) để làm môi trường build frontend
FROM node:22-alpine AS frontend-builder

# Thiết lập thư mục làm việc mặc định trong container là /app (tự tạo nếu chưa có)
WORKDIR /app

# Copy các file quản lý thư viện trước để tận dụng cơ chế cache của Docker
# (Giúp bỏ qua bước cài đặt lại thư viện nếu file này không thay đổi, tăng tốc độ build)
COPY package*.json ./
RUN npm ci

# Copy toàn bộ mã nguồn của dự án vào thư mục làm việc hiện tại trong container
COPY . .

# Khai báo build argument cho Clerk public key (khóa công khai để xác thực người dùng)
ARG NEXT_PUBLIC_CLERK_PUBLISHABLE_KEY
# Thiết lập biến môi trường phục vụ cho quá trình build của Next.js
ENV NEXT_PUBLIC_CLERK_PUBLISHABLE_KEY=$NEXT_PUBLIC_CLERK_PUBLISHABLE_KEY

# Lưu ý: Docker có thể cảnh báo về việc "lộ secrets trong ARG/ENV" - điều này hoàn toàn OK!
# Khóa NEXT_PUBLIC_CLERK_PUBLISHABLE_KEY là công khai (bắt đầu bằng pk_) nên không cần ẩn đi.

# Thực hiện build ứng dụng Next.js (Lệnh này sẽ tạo ra thư mục 'out' chứa toàn bộ file HTML/CSS/JS tĩnh)
RUN npm run build

# Bước 2: Tạo container Python chạy ứng dụng thực tế (Backend & Web Server)
# Sử dụng Python phiên bản 3.12 bản slim để tối ưu dung lượng container cuối cùng
FROM python:3.12-slim

# Thiết lập thư mục làm việc mặc định trong container là /app (tự tạo nếu chưa có)
WORKDIR /app

# --- Tích hợp AWS Lambda Web Adapter ---
# Copy file chạy (binary) của Lambda Adapter từ image của AWS vào thư mục extension của hệ thống.
# File này chỉ chạy khi deploy lên AWS Lambda, chạy Docker ở máy cá nhân (local) sẽ không bị ảnh hưởng.
COPY --from=public.ecr.aws/awsguru/aws-lambda-adapter:1.0.0 /lambda-adapter /opt/extensions/lambda-adapter

# Khai báo cổng (Port) mà FastAPI sẽ lắng nghe (Lambda Web Adapter sẽ chuyển tiếp request vào cổng này)
ENV PORT=8000

# Bật chế độ response streaming của Lambda Adapter (Bắt buộc phải có để các API dạng Server-Sent Events - SSE
# hoặc luồng dữ liệu streaming như Chatbot AI hoạt động real-time từ đầu đến cuối)
ENV AWS_LWA_INVOKE_MODE=response_stream
# --- Kết thúc phần cấu hình Lambda Web Adapter ---

# Copy file danh sách thư viện Python và thực hiện cài đặt (không lưu cache để giảm dung lượng container)
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Copy file chạy FastAPI server vào container
COPY api/server.py .

# Copy toàn bộ thư mục tĩnh Next.js đã build từ Bước 1 sang thư mục /app/static của container Python này
COPY --from=frontend-builder /app/out ./static

# Lệnh kiểm tra sức khỏe hệ thống (Chỉ dùng khi test Docker ở local; AWS Lambda không sử dụng lệnh này)
# Cứ mỗi 30 giây sẽ gửi request thử tới endpoint /health để kiểm tra xem server còn sống hay không.
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://localhost:8000/health')"

# Khai báo cổng 8000 ra bên ngoài container
EXPOSE 8000

# Lệnh khởi chạy FastAPI server bằng Uvicorn
CMD ["uvicorn", "server:app", "--host", "0.0.0.0", "--port", "8000"]