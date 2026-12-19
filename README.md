PLAYit Pro — Combined Date Sorting + Android Music Notification Update

Replace these files in your GitHub repository:
1. lib/main.dart
2. lib/players.dart
3. .github/workflows/build.yml

WHAT CHANGED
- Video and Music Date sorting now reads Android MediaStore DATE_ADDED. Newest puts the most recently added media first; Oldest puts the oldest first.
- Name, Length, and Size sorting branches are preserved.
- Folder Date sorting uses the same MediaStore timestamp lookup.
- The workflow generates MainActivity.kt automatically during the build and adds the native MediaStore date lookup to the existing method channel.
- Android music notification setup keeps just_audio_background, AudioService, MediaButtonReceiver, foreground-service permissions, and AudioServiceFragmentActivity.
- Notification channel ID is refreshed to v3 and a dedicated monochrome drawable notification icon is generated instead of reusing the adaptive launcher icon.
- The media notification is still tied only to the just_audio music player; video playback is not connected to this notification service.

IMPORTANT
- Do NOT create an android folder or manually create MainActivity.kt. The GitHub Actions workflow runs `flutter create . --platforms=android` and generates MainActivity.kt with the correct package name.
- The latest GitHub APK was inspected: its manifest contains AudioService, MediaButtonReceiver, WAKE_LOCK, FOREGROUND_SERVICE, FOREGROUND_SERVICE_MEDIA_PLAYBACK, and POST_NOTIFICATIONS. This confirms those components/permissions were packaged, but does not prove Android successfully posted a notification while music was playing.
- The source changes and ZIP structure were checked. A Flutter/Gradle build of this updated ZIP and a real phone notification/lock-screen test have NOT yet been run. The new APK must be built by GitHub Actions and tested on the phone before the media-controls fix can be called confirmed.
