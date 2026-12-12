# Helpful Utilities · الخدمات المساعدة

A lightweight native macOS menu bar app that brings clipboard history, quick notes, app shortcuts, and window switching together. Built with Swift and AppKit. The interface is in Arabic.

[Download the latest release](https://github.com/XODQS/helpful-utilities-macos/releases/latest) · [العربية](#العربية) · [Build from source](#build-from-source)

## Window previews in 2.0

![Two sample windows from one app in the Arabic switcher](Window-Previews.png)

| Action | Result |
| --- | --- |
| Tap Command–Tab | Return to the previous app without waiting for images. |
| Hold Command after Tab | See one card per app, with a snapshot of its front visible window when available. |
| Tab / Shift–Tab or ← / → | Move forward or back. |
| ↓ / ↑ | Browse windows of the selected app or return to the app list. |
| Release Command / Escape | Choose the highlighted item or cancel. |
| Open **النوافذ** from the menu bar | Search by app or window title, page through six cards at a time, and click or press Return to open a window. |

To enable snapshots on macOS 14 or later, choose **النوافذ → تفعيل المعاينات** and allow Screen Recording if prompted. The gear menu also offers **عرض صور مصغّرة للنوافذ**. When access is unavailable, or a window is minimized, protected, or cannot be identified reliably, the app can show an icon instead. These are snapshots, not continuous video. Images stay in memory for the open gallery and are discarded on close.

## Features

- **Clipboard** — Search recent copied text from the menu bar or with Control–Option–V. Choose an item and paste it with Command–V. History can be paused or cleared.
- **Quick notes** — Seven locally saved notes, with Markdown preview and text import and export.
- **App shortcuts** — Tap and release Right Command to display the frontmost app's menu shortcuts. Search, select an enabled command, or print the list and save it as PDF. The gear menu offers alternative hold gestures and adjustable delays.
- **Menu bar** — Switch between all four tabs in one fixed-size panel. Search results use reusable rows. Window discovery and shortcut reading run in the background.
- **Screenshots** — View enabled macOS screenshot shortcuts and open capture tools from the shortcuts panel.

## Compatibility

| Requirement | Support |
| --- | --- |
| Processor | Apple Silicon, including M1 and later. The build targets arm64. |
| Mac models | Apple Silicon MacBook Air, MacBook Pro, Mac mini, iMac, Mac Studio, and Mac Pro. |
| macOS | macOS 13 or later. Window thumbnails need macOS 14 or later. |
| Intel Macs | The provided build targets Apple Silicon. |
| Language | Arabic interface. |

Development and basic tests were performed on an M1 Mac. Other Apple Silicon models and macOS versions have not been individually tested.

## Setup and permissions

Download and unzip the arm64 archive, or build from source. Quit any earlier copy, then move the app to Applications before opening it. The downloadable build is ad-hoc signed and has no Apple notarization. Click the four-square icon in the menu bar, then use the gear menu to enable clipboard recording and optional features.

- **Accessibility / Device Control and Data Access** is used to read app menus and switch windows.
- **Input Monitoring** may be requested for global keyboard shortcuts.
- **Screen Recording** is used for optional window previews and screenshot commands.

Clipboard history and notes are stored locally in the macOS user account. History keeps up to 80 text items and can be turned off. Notes do not sync through iCloud. App shortcuts depend on what each app exposes through its menus. Window and preview availability varies by app and workspace.

Updates use the same local data folder. Because builds are signed locally, macOS may ask you to allow the updated app again in System Settings → Privacy & Security.

## Build from source

On an Apple Silicon Mac, install Xcode or Xcode Command Line Tools, then run from the repository root:

```sh
zsh ./build.sh "/private/tmp/Helpful Utilities.app"
"/private/tmp/Helpful Utilities.app/Contents/MacOS/HelpfulUtilities" --self-test
```

Choose a new output path if that app already exists. The build uses the system Swift compiler and Apple frameworks, and signs the output locally with an ad-hoc signature.

## العربية

**الخدمات المساعدة** يجمع الحافظة والملاحظات واختصارات التطبيقات وتبديل النوافذ في أيقونة واحدة. اضغط ⌘ اليمين وأفلته لعرض اختصارات التطبيق الأمامي، واستخدم ⌘⇥ للتنقل بين النوافذ. إعدادات التسجيل والأذونات والاختصارات متاحة من أيقونة الترس.

### معاينات النوافذ في الإصدار 2.0

افتح تبويب **النوافذ** واضغط **تفعيل المعاينات**. اسمح للتطبيق بتسجيل الشاشة إذا طلب macOS الإذن، وأعد فتحه إذا طلب النظام ذلك. تتطلب المعاينات macOS 14 أو أحدث. يمكنك إيقافها من خيار **عرض صور مصغّرة للنوافذ** في قائمة الترس.

اضغط ⌘⇥ للعودة للتطبيق السابق. استمر بالضغط على ⌘ وكرّر Tab للتنقّل بين التطبيقات، أو أضف Shift للرجوع. تظهر معاينة النافذة الأمامية لكل تطبيق متى توفرت. تبقى الصور في الذاكرة أثناء العرض وتُمسح عند إغلاقه. قد تظهر أيقونة بدل الصورة للنوافذ المصغّرة أو المحمية، أو عند تعذّر التعرّف على النافذة. اضغط ↓ لاختيار نافذة من التطبيق المحدد، و↑ للعودة إلى شريط التطبيقات. أفلت ⌘ للاختيار أو اضغط Esc للإلغاء.

من شريط القوائم، تنقّل بين التبويبات الأربعة داخل اللوحة نفسها. في تبويب **النوافذ** ابحث باسم التطبيق أو عنوان النافذة، ثم انقر على البطاقة أو استخدم الأسهم واضغط مفتاح الإدخال. في تبويب **الاختصارات** ابحث باسم الأمر أو القائمة أو مفاتيح الاختصار.

تفتح الملاحظات على آخر ملاحظة اخترتها. تتحدّث الحافظة عند فتحها إذا كان التسجيل مفعّلًا، وتعرض تاريخ النصوص المنسوخة في الأيام السابقة.

يستهدف التطبيق أجهزة ماك بمعالجات Apple Silicon ونظام macOS 13 أو أحدث. الملاحظات وسجل الحافظة محفوظان محليًا. جُرّبت الوظائف الأساسية على جهاز M1.

## License

Copyright (C) 2026 Helpful Utilities contributors.

Licensed under the GNU General Public License, version 2 only (`GPL-2.0-only`). See [LICENSE](LICENSE).
