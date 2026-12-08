# Install Android with one PowerShell command

The installer downloads a prebuilt APK from a public GitHub Release, verifies its
SHA-256 checksum, and installs it on a USB-connected Android phone using ADB.
Employees do not need Git, Python, Java, or Android Studio. The existing backend
must still be running and reachable for sign-in and work orders.

**First-release requirement:** the installer cannot download an app until an owner
publishes a release containing both `LAMWorkOrder.apk` and `SHA256SUMS.txt`.
The source code alone is not an installable Android app.

## App owner: build the first signed APK

1. Open the current `android` project in Android Studio. Check the intended source
   branch and backend address in `app/build.gradle.kts` (currently
   `http://50.190.210.154:5081/`).
2. Use **Build > Generate Signed App Bundle or APK**, choose **APK**, then **Next**.
3. Choose the existing keystore and key alias if you already have a release key.
   If you have never made a release key, use **Create new**, save it outside the
   repository, and back it up with its passwords. Never upload the `.jks`,
   `.keystore`, or passwords to GitHub or chat.
4. Choose the **release** build variant and finish the wizard. Follow Android
   Studio's **locate** link to the generated APK. The exact output folder depends
   on the selected destination.
5. Test that APK on a phone and confirm sign-in and work orders work.

Use the same signing key for every future release. Android Studio's normal Run
button typically installs a debug-signed app. A new release key cannot replace
that debug app in place. If Android reports incompatible signatures, stop and
plan the migration; this installer never uninstalls an existing app or clears
its data. Do not promise an in-place update across different keys.

For each update, increase `versionCode` in `android/app/build.gradle.kts`; update
`versionName` as appropriate, then generate another APK with the same key.

## App owner: upload the APK and checksum

You can prepare the files without running any scripts from this repository.
Copy the signed APK into a new folder, rename the copy **LAMWorkOrder.apk**, and
open PowerShell in that folder. Run:

```powershell
$apkHash = (Get-FileHash .\LAMWorkOrder.apk -Algorithm SHA256).Hash.ToLowerInvariant()
"$apkHash  LAMWorkOrder.apk" | Set-Content .\SHA256SUMS.txt -Encoding ascii
```

Alternatively, from the repository root:

```powershell
.\scripts\prepare-android-download.ps1 -ApkPath 'C:\path\to\app-release.apk'
```

The helper writes the same two files into `dist\android-download`. It packages
the APK you select; it does not build, sign, or validate its app identity.

1. Open <https://github.com/brutus1214/LAMWorkOrder/releases> and choose
   **Draft a new release** (or **Create a new release** for the first one).
2. Create a new tag, for example `android-v1.0.0-build1`. Select the source branch
   or commit you actually used to build the APK; normally
   `agent/kotlin-python-restart`.
3. Title it `LAMWorkOrder Android 1.0.0` and describe the version's changes.
4. Attach **both** `LAMWorkOrder.apk` and `SHA256SUMS.txt` as release assets.
   Do not use the repository's source-file upload button.
5. Publish the release. Keep **Set as a pre-release** unchecked for staff installs.

Do not publish credentials or a signing keystore. Keep old releases intact and
publish updates under new tags. The installer chooses the most recently published
non-draft, non-prerelease Android release among the latest 100 releases containing
both exact filenames. Other releases, including iOS releases, are ignored.

## Staff: install on a phone

After the first APK release is published:

1. On an Android 8.0 or newer phone, enable **Developer options > USB debugging**.
   On a Samsung, Developer options is enabled from **About phone > Software
   information > Build number** (tap seven times). On a Pixel, Build number is in
   **About phone**.
2. Connect a USB data cable, unlock the phone, and approve **Allow USB debugging**.
3. Open a normal Windows PowerShell window and run:

```powershell
irm https://raw.githubusercontent.com/brutus1214/LAMWorkOrder/agent/android-usb-installer/setup.ps1 | iex
```

The script reuses ADB if found. Otherwise it asks before downloading Google's
Platform-Tools into `%LOCALAPPDATA%\LAMWorkOrder\installer`. It checks the APK
before installing anything. Android may ask you to approve the installation.

Run the same command for future updates. Compatible updates use `adb install -r`
to retain app data. Signature mismatches and downgrades stop with instructions;
the script never automatically removes the existing app. The app opens after a
successful installation. Sign in with your LAMWorkOrder account.

The one-liner downloads and executes the script from this repository. To review it
first, download `setup.ps1`, read it, then run it locally. Advanced options:

```powershell
.\setup.ps1 -Serial 'PHONE_SERIAL'
.\setup.ps1 -DownloadOnly
```

If the phone is not found, use a data-capable cable, unlock the screen, check the
authorization prompt, and install the manufacturer's Windows USB driver if needed.
If multiple USB phones are connected, disconnect the others or specify `-Serial`.
You can turn off USB debugging after installation. The phone uses its normal
internet connection to reach the backend; it does not need to stay attached by USB.
