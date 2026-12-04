// SPDX-FileCopyrightText: 2026 Shotwell contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

// Vala registers the GType of a class that has no base class the first time the class is used, with
// g_type_register_fundamental (g_type_fundamental_next (), ...). The two calls are not atomic: if two
// threads register two such classes at the same moment they get the same type id, one registration
// fails (the type is 0), and the g_once_init_leave_pointer of that class then never leaves, so that
// the next thread that uses the class waits for ever.
//
// The classes that the threads of the import and of the library monitor use first are registered here,
// on the main thread, before any thread is started. A class that a thread is the first to use must be
// listed; the list is the classes that a headless import of JPEGs, RAW files, RAW+JPEG pairs, other
// formats and videos registers on a thread (found by logging the calls of g_type_register_fundamental
// of an import, see docs/startup-time-notes.md). In a -Dbenchmark build a registration on another thread
// after this function stops the process with the name of the class (util/type-registration-check.c), so
// that a missing entry is a failure of the benchmark and the equivalence matrix, not a hang.
namespace TypeRegistration {

public void register_types_used_by_threads() {
    // The get_type functions are declared G_GNUC_CONST, so the C compiler drops a call whose value
    // is not used: every value is checked.
    Type[] types = {
        typeof(ImportList),
        typeof(BudgetHold),
        typeof(ContentHashesBuilder),
        typeof(ContentHasher),
        typeof(ContentHashes),
        typeof(FileFacts),
        typeof(PhotoAnalysis),
        typeof(PhotoThumbnails),
        typeof(JpegAnalysis),
        typeof(EncodedThumbnail),
        typeof(BackingPhotoRow),
        typeof(PhotoFileInterrogator),
        typeof(PhotoFileSniffer),
        typeof(PhotoFileAdapter),
        typeof(PhotoPreview),
        typeof(DetectedPhotoInformation),
        typeof(KeywordTransformer),
        typeof(HierarchicalKeywordField),
        typeof(MetadataDateTime),
        typeof(Thumbnails),
        typeof(RawDevelopment),
        typeof(GRaw.Processor),
        typeof(GRaw.ProcessedImage),
        typeof(VideoReader),
        typeof(QuickTimeMetadataLoader),
        typeof(VideoImportParams),
        typeof(VideoAnalysis),
        typeof(AVIMetadataLoader),
        typeof(ImportMadeFiles),
        typeof(ImportIndex),
        typeof(LibraryFiles.UnitFile)
    };
    
    QuickTimeMetadataLoader.register_types();
    AVIMetadataLoader.register_types();
    ImportMadeFiles.register_types();
    ImportIndex.register_types();
    
    foreach (Type type in types)
        assert(type != Type.INVALID);
    // the re-import of a changed file by the library monitor (PhotoMonitor's jobs)
    foreach (Type type in Photo.get_reimport_types())
        assert(type != Type.INVALID);

#if BENCHMARK
    // from here on a registration on any other thread stops the process (util/type-registration-check.c)
    set_main_thread();
#endif
}

#if BENCHMARK
[CCode (cname = "type_registration_check_set_main_thread")]
private extern void set_main_thread();
#endif

}
