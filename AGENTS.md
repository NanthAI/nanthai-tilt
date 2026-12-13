# Tilt development

SSD space is limited. Use at most one simulator at a time. Prefer the iPhone Duo for checks that depend on the fold. Check the installed runtimes and booted devices before starting. Keep one device only while actively iterating. Shut it down and remove the test device at the end of the session. Clean up temporary screenshots, recordings, build products and extra simulator disk images created for the task. Preserve unrelated devices, project files and user data.

Keep derived data under `.build/`. Regenerate the component previews with `Scripts/snapshots.sh` as needed. Keep binaries, generated images and signing material out of Git.

Run `Scripts/verify.sh` for the local checks and `Scripts/check-xcode.sh` for the unsigned native builds. When changing target membership or project settings, update `Scripts/project.py` and regenerate the project.
