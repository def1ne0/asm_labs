@echo off
cd bin
if exist *.* del /q *.*
tasm /m9 ..\%1.asm
if errorlevel 1 goto err
tlink /t %1.obj
if errorlevel 1 goto err
cd ..
echo BUILD OK
goto end

:err
cd ..
echo BUILD FAILED!
:end
