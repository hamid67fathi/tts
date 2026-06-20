# Persian TTS — راهنمای Cursor

## ساختار فایل‌ها

```
persian-tts-setup/
├── .cursorrules          ← دستورات خودکار Cursor
├── scripts/
│   ├── deploy.sh         ← اسکریپت deploy یکجا
│   ├── app.py            ← FastAPI backend
│   ├── persian-tts.conf  ← Supervisor config
│   └── nginx.conf        ← Nginx config
└── web/
    └── index.html        ← صفحه تست وب
```

## دستورالعمل برای Cursor

### ۱. پروژه را در Cursor باز کن

### ۲. SSH را وصل کن
در Cursor یا ترمینال داخل Cursor:
- به تب Remote / SSH برو
- آدرس سرور، یوزر و پسورد را وارد کن

### ۳. به Cursor بگو:
```
Connect to my server via SSH and deploy the Persian TTS system.
Follow the .cursorrules file step by step.
After connecting, run this command to deploy everything:

bash -c "$(curl -fsSL https://raw...)" 

Or upload and run scripts/deploy.sh then copy web/index.html to /var/www/persian-tts/
```

### یا دستور مستقیم به Cursor:
```
1. SSH to my server
2. Upload scripts/deploy.sh to /tmp/deploy.sh  
3. Run: chmod +x /tmp/deploy.sh && bash /tmp/deploy.sh
4. Upload web/index.html to /var/www/persian-tts/index.html
5. Test: curl http://localhost/api/health
```

## بعد از deploy

| آدرس | توضیح |
|------|-------|
| `http://IP/` | صفحه تست وب |
| `http://IP/api/health` | وضعیت سرویس |
| `http://IP/api/tts` | API endpoint |

## مشکل‌یابی

```bash
# وضعیت سرویس
supervisorctl status persian-tts

# لاگ‌ها
tail -f /var/log/supervisor/persian-tts.log

# تست API
curl -X POST http://localhost:8000/tts \
  -H "Content-Type: application/json" \
  -d '{"text":"سلام دنیا"}'

# restart
supervisorctl restart persian-tts
```

## نکات مهم
- مدل XTTS v2 حدود **3-5 GB** دانلود دارد — اولین بار طول می‌کشد
- در CPU mode هر جمله حدود **10-30 ثانیه** طول می‌کشد
- با GPU (CUDA) به **1-3 ثانیه** کاهش می‌یابد
- صداهای تولیدشده cache می‌شوند — درخواست‌های تکراری فوری هستند
