@echo off
chcp 65001 >nul
:: Run once as administrator: lets the phone reach port 3210 on private (home) Wi-Fi only.
netsh advfirewall firewall delete rule name="FeiYu DSH Bridge" >nul 2>nul
netsh advfirewall firewall add rule name="FeiYu DSH Bridge" dir=in action=allow protocol=TCP localport=3210 profile=private
pause
