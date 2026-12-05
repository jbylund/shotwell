// SPDX-FileCopyrightText: 2026 Shotwell contributors
// SPDX-License-Identifier: LGPL-2.1-or-later

// Vala registers the GType of a class that has no base class the first time the class is used, with
// g_type_register_fundamental (g_type_fundamental_next (), ...). The two calls are not atomic: if two
// threads register two such classes at the same moment they get the same type id, one registration
// fails, and the next thread that uses the class waits for ever.
//
// The classes that the threads of the import and of the library monitor use first are registered here,
// on the main thread, before any thread is started. The list is what a headless import of every file
// format registers on a thread (docs/startup-time-notes.md). In a -Dbenchmark build a registration on
// another thread after this function stops the process with the name of the class
// (util/type-registration-check.c), so that a missing entry fails the benchmark and does not hang.
namespace TypeRegistration {

public void register_types_used_by_threads() {
    // G_GNUC_CONST: the C compiler drops a call whose value is not used, so every value is checked.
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
        typeof(VideoAnalysis),
        typeof(AVIMetadataLoader),
        typeof(ImportMadeFiles),
        typeof(ImportIndex),
        typeof(LibraryFiles.UnitFile)
    };
    
    QuickTimeMetadataLoader.register_types();
    AVIMetadataLoader.register_types();
    ImportIndex.register_types();
    
    foreach (Type type in types)
        assert(type != Type.INVALID);
    // the re-import of a changed file by the library monitor (PhotoMonitor's jobs)
    foreach (Type type in Photo.get_reimport_types())
        assert(type != Type.INVALID);

#if BENCHMARK
    set_main_thread();
#endif
}

#if BENCHMARK
[CCode (cname = "type_registration_check_set_main_thread")]
private extern void set_main_thread();
#endif

}
