@echo off
net session >nul 2>&1 || (powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs" & exit /b)
certutil -addstore -f Root "%~dp0pipa_test_cert.cer"
certutil -addstore -f TrustedPublisher "%~dp0pipa_test_cert.cer"
echo Installed pipa test signing certificate into Root and TrustedPublisher stores.
pause