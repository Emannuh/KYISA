@echo off
echo ============================================
echo   KYISA Development Server
echo ============================================
echo.

:: Activate Python venv
if exist venv\Scripts\activate.bat (
    call venv\Scripts\activate
) else (
    echo venv not found. Create it with:
    echo   python -m venv venv
    echo   venv\Scripts\pip install -r requirements.txt
    exit /b 1
)

:: Start Django dev server
echo Starting Django on http://127.0.0.1:8000 ...
python manage.py runserver 8000
