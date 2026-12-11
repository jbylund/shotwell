// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// ImportResult.convert_error() knows the errors of the camera, which are defined in the camera code: a test that
// compiles ImportResult.vala without it has this instead
public errordomain GPhotoError {
    LIBRARY
}
