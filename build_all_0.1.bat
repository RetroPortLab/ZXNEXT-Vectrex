@echo off
setlocal enabledelayedexpansion
rem NEXTVectrex (KS3): builds the core in a fresh Vivado, then copies the
rem bitstream to any Next SD card it finds (TBBLUE.FW or \machines), into
rem \machines\vectrex (made if missing, with its core.cfg and core.nxi), and
rem makes \vectrex for the cartridges, the BIOS and
rem the overlays.
rem The version is in VERSION (one line); this file is named for it
rem (build_all_0.1.bat now) and is renamed with every one.
rem It also makes the release: release\ZXNEXT-Vectrex v<version>\ (the files
rem as they go on the SD card) and release\ZXNEXT-Vectrex v<version>.zip.
rem Vivado's output goes to vivado\build\vivado.log too.
rem If the build fails, vivado\build\utilization_synth_hier.rpt says how
rem big each part came out (it is written before placing).
rem Made by Claude for Tyke's Retro Port Lab builds.
cd /d "%~dp0vivado"

rem ---- find Vivado (PATH first, then the usual install folders)
set VIV=
where vivado.bat >nul 2>&1 && set VIV=vivado
if not defined VIV for /d %%D in (D:\AMDDesignTools\* C:\AMDDesignTools\* E:\AMDDesignTools\* C:\Xilinx\Vivado\* D:\Xilinx\Vivado\* C:\Xilinx\* D:\Xilinx\*) do (
	if exist "%%D\Vivado\bin\vivado.bat" set "VIV=%%D\Vivado\bin\vivado.bat"
	if exist "%%D\bin\vivado.bat" set "VIV=%%D\bin\vivado.bat"
)
if not defined VIV (
	echo Vivado not found. Run this from a Vivado command prompt, or add its bin folder to PATH.
	pause & exit /b 1
)
echo Vivado: !VIV!

rem ---- the release name, from VERSION
set VER=
set /p VER=<..\VERSION
if not defined VER ( echo No VERSION file in the core's folder. & pause & exit /b 1 )
set "VER=!VER: =!"
set "REL=ZXNEXT-Vectrex v!VER!"
rem (0.8) the Next cores' shared corever tools (not in this repository)
set "CVDIR=%~dp0..\..\tools_misc\corever"
echo Release: !REL!
set FAILED=

echo.
echo ===== Vectrex =====
if not exist "build\" mkdir "build"
if exist "build\nextvectrex.bit" del "build\nextvectrex.bit"
call "!VIV!" -mode batch -nojournal -log build\vivado.log -source build.tcl
if not exist "build\nextvectrex.bit" ( echo *** Vectrex FAILED *** & set "FAILED=!FAILED! Vectrex" )

rem ---- (0.8) corever (1.1) must read the version back from the .bit; if not,
rem the file goes nowhere.  (Without the shared tools, the check is skipped.)
if exist "build\nextvectrex.bit" (
	if exist "!CVDIR!\check_version.bat" (
		echo.
		set SHOWN=
		if exist "build\version.txt" set /p SHOWN=<"build\version.txt"
		call "!CVDIR!\check_version.bat" "build\nextvectrex.bit" "!SHOWN!"
		if errorlevel 1 (
			echo *** VERSION CHECK FAILED: nothing copied ***
			set "FAILED=!FAILED! version"
			move /y "build\nextvectrex.bit" "build\nextvectrex_badversion.bit" >nul
		)
	) else echo corever tools not found: the .bit's version is not checked
)

if exist "build\nextvectrex.bit" (
	echo.
	echo ===== release\!REL! =====
	if exist "..\release\!REL!\" rmdir /s /q "..\release\!REL!"
	if not exist "..\release\!REL!\machines\vectrex\" mkdir "..\release\!REL!\machines\vectrex"
	if not exist "..\release\!REL!\vectrex\overlays\" mkdir "..\release\!REL!\vectrex\overlays"
	copy /y "build\nextvectrex.bit" "..\release\!REL!\machines\vectrex\core3.bit" >nul
	copy /y "..\sdcard\machines\vectrex\core.cfg" "..\release\!REL!\machines\vectrex\" >nul
	if exist "..\sdcard\machines\vectrex\core.nxi" copy /y "..\sdcard\machines\vectrex\core.nxi" "..\release\!REL!\machines\vectrex\" >nul
	copy /y "..\sdcard\vectrex\readme.txt" "..\release\!REL!\vectrex\" >nul
	copy /y "..\sdcard\vectrex\overlays\readme.txt" "..\release\!REL!\vectrex\overlays\" >nul
	copy /y "..\README.md" "..\release\!REL!\" >nul
	if exist "..\release\!REL!.zip" del "..\release\!REL!.zip"
	powershell -NoProfile -Command "Compress-Archive -Path '..\release\!REL!\*' -DestinationPath '..\release\!REL!.zip' -Force" && echo   release\!REL!.zip
	rem (the next build's VERSION must not be lower than this)
	>"..\release\last_version.txt" echo !VER!
)

echo.
echo ===== copying to SD cards =====
set FOUND=
rem (a Next card: TBBLUE.FW at its root, or a \machines folder)
for %%L in (D E F G H I J K L M N O P Q R S T U V W X Y Z) do (
 set CARD=
 if exist "%%L:\TBBLUE.FW" set CARD=1
 if exist "%%L:\machines\" set CARD=1
 if "!CARD!"=="1" (
	set FOUND=1
	echo SD card on %%L:
	if exist "build\nextvectrex.bit" (
		if not exist "%%L:\machines\vectrex\" mkdir "%%L:\machines\vectrex"
		copy /y "build\nextvectrex.bit" "%%L:\machines\vectrex\core3.bit" >nul && echo   machines\vectrex\core3.bit
		copy /y "..\sdcard\machines\vectrex\core.cfg" "%%L:\machines\vectrex\" >nul
		if exist "..\sdcard\machines\vectrex\core.nxi" if not exist "%%L:\machines\vectrex\core.nxi" copy /y "..\sdcard\machines\vectrex\core.nxi" "%%L:\machines\vectrex\" >nul
		if not exist "%%L:\vectrex\" mkdir "%%L:\vectrex"
		if not exist "%%L:\vectrex\overlays\" mkdir "%%L:\vectrex\overlays"
		rem (Tyke's own BIOS files and overlays, from local_sd: never in the release or the repository)
		if exist "..\local_sd\vectrex\" xcopy /y /d /e /i /q "..\local_sd\vectrex" "%%L:\vectrex" >nul && echo   vectrex\ ^(BIOS files, overlays^)
		if not exist "%%L:\vectrex\readme.txt" copy /y "..\sdcard\vectrex\readme.txt" "%%L:\vectrex\" >nul
	)
) )
if not defined FOUND echo No Next SD card found: copy vivado\build\nextvectrex.bit to \machines\vectrex\core3.bit by hand.
echo.
if defined FAILED ( echo FAILED:!FAILED!  -- tell Claude, and send vivado\build\ reports if asked ) else echo Build OK: !REL!
pause
