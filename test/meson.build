# SPDX-FileCopyrightText: Software Freedom Conservancy Inc.
# SPDX-License-Identifier: LGPL-2.1-or-later
natural_collate_test = executable('natural-collate-test',
                                  ['NaturalCollate-Test.vala', 'NaturalCollate.vala'],
                                  dependencies : gio)

jfif_support_test = executable('jfif-support-test',
                               ['jfif/JfifSupport-Test.vala',
                                'jfif/PhotoFileSniffer.vala',
                                'jfif/PhotoFileAdapter.vala',
                                'jfif/JfifSupport.vala',
                                'jfif/GlycinSupport.vala',
                                'ThumbnailMaker.vala',
                                'jfif/SvgSupport.vala',
                                'jfif/KeyValueMap.vala',
                                'jfif/Dimensions.vala',
                                'jfif/string.vala',
                                'jfif/file.vala',
                                'jfif/ContentHash.vala',
                                'jfif/BlockReader.vala',
                                'jfif/util_core-stub.vala',
                                'jfif/ProgressMonitor-stub.vala',
                                'jfif/PhotoMetadata-stub.vala',
                                'jfif/PhotoFileFormat-jfifstub.vala',
                                'jfif/util_image-stub.vala'],
                               dependencies : [gio, gee, gtk, gexiv2, math, glycin, libjpeg, posix],
                               include_directories : [vapi_incdir, xxhash_incdir],
                               vala_args : ['--pkg', 'xxh3', '--pkg', 'jpeg-scaled'],
                               c_args : ['-DTEST_DATA_DIR="@0@"'.format(meson.current_source_dir())]
                             )

raw_developer_test = executable('raw-developer-test',
                                ['raw-developer/RawDeveloper-Test.vala',
                                 'raw-developer/RawSupport.vala',
                                 'raw-developer/RawDevelopment.vala',
                                 'raw-developer/GRaw.vala',
                                 'raw-developer/PhotoFileSniffer.vala',
                                 'raw-developer/PhotoFileAdapter.vala',
                                 'raw-developer/JfifSupport.vala',
                                 'raw-developer/GlycinSupport.vala',
                                 'ThumbnailMaker.vala',
                                 'raw-developer/KeyValueMap.vala',
                                 'raw-developer/Dimensions.vala',
                                 'raw-developer/string.vala',
                                 'raw-developer/file.vala',
                                 'raw-developer/ContentHash.vala',
                                 'raw-developer/BlockReader.vala',
                                 'raw-developer/RawDeveloper-stubs.vala',
                                 'jfif/util_core-stub.vala',
                                 'jfif/ProgressMonitor-stub.vala',
                                 'jfif/PhotoFileFormat-jfifstub.vala',
                                 'jfif/util_image-stub.vala'],
                                dependencies : [gio, gee, gtk, libraw, math, glycin, libjpeg, posix],
                                include_directories : [vapi_incdir, xxhash_incdir],
                                vala_args : ['--pkg', 'xxh3', '--pkg', 'jpeg-scaled'],
                                c_args : ['-DTEST_DATA_DIR="@0@"'.format(meson.current_source_dir())]
                              )
sorted_list_test = executable('sorted-list-test',
                              ['SortedList-Test.vala', 'SortedList.vala', 'TieredList.vala'],
                              dependencies : [gee, gio])
data_collection_test = executable('data-collection-test',
                                  ['DataCollection-Test.vala',
                                   'core/DataCollection.vala',
                                   'core/DataObject.vala',
                                   'core/DataSet.vala',
                                   'core/Alteration.vala',
                                   'SortedList.vala',
                                   'TieredList.vala'],
                                  dependencies : [gee, gio])

tiered_list_test = executable('tiered-list-test',
  ['TieredList-Test.vala', 'TieredList.vala'],
  dependencies: [gee])

regexp_replace_test = executable('regexp-replace-test',
                                 ['RegexpReplace.vala', 'DatabaseTable.vala'],
                                 dependencies: [gee, gio, sqlite])

database_transaction_test = executable('database-transaction-test',
                                 ['testDatabaseTransaction.vala', 'DatabaseTable.vala'],
                                 dependencies: [gee, gio, sqlite])

tag_table_test = executable('tag-table-test',
                            ['testTagTable.vala', 'TagTable.vala', 'DatabaseTable.vala'],
                            dependencies: [gee, gio, sqlite])

asyncable_background_job_test = executable('asyncable-background-job-test',
  ['testAsyncableBackgroundJob.vala'],
  dependencies: [gee, gio, threads_lib_dep])

# Sidebar.Tree with a Gtk.TreeStore and fake entries; stubs.vala stands in for the rest of the
# application. It needs a display, which xvfb-run provides when it is installed; without any
# display the test is skipped.
sidebar_tree_test = executable('sidebar-tree-test',
                               ['sidebar/SidebarTree-Test.vala',
                                'sidebar/stubs.vala',
                                'sidebar/Tree.vala',
                                'sidebar/Branch.vala',
                                'sidebar/Entry.vala',
                                'sidebar/common.vala'],
                               dependencies : [gio, gee, gtk])
xvfb_run = find_program('xvfb-run', required : false)
sidebar_tree_env = environment()
sidebar_tree_env.set('GTK_A11Y', 'none')
sidebar_tree_env.set('GSETTINGS_BACKEND', 'memory')

test('natural-collate', natural_collate_test)
test('jfif-support', jfif_support_test)
test('raw-developer', raw_developer_test)
test('sorted-list', sorted_list_test)
test('tiered-list', tiered_list_test)
test('data-collection', data_collection_test)
test('regexp-replace', regexp_replace_test)
test('database-transaction', database_transaction_test)
test('tag-table', tag_table_test)
test('asyncable-background-job', asyncable_background_job_test)

byte_budget_test = executable('byte-budget-test',
  ['testByteBudget.vala'],
  dependencies: [gee, gio, threads_lib_dep])

test('byte-budget', byte_budget_test)

content_hash_test = executable('content-hash-test',
  ['ContentHash-Test.vala', 'ContentHash.vala', 'BlockReader.vala'],
  include_directories : [vapi_incdir, xxhash_incdir],
  vala_args : ['--pkg', 'xxh3'],
  dependencies: [gio, posix])

test('content-hash', content_hash_test)

reorder_buffer_test = executable('reorder-buffer-test',
  ['testReorderBuffer.vala'],
  dependencies: [gee, gio, threads_lib_dep])

test('reorder-buffer', reorder_buffer_test)

block_reader_test = executable('block-reader-test',
  ['testBlockReader.vala', 'BlockReader.vala'],
  dependencies: [gee, gio, posix])

test('block-reader', block_reader_test)

jpeg_scaled_test = executable('jpeg-scaled-test',
  ['testJpegScaled.vala'],
  include_directories : vapi_incdir,
  vala_args : ['--pkg', 'jpeg-scaled'],
  dependencies : [gio, libjpeg],
  c_args : ['-DTEST_DATA_DIR="@0@"'.format(meson.current_source_dir())])

test('jpeg-scaled', jpeg_scaled_test)

buffered_file_reader_test = executable('buffered-file-reader-test',
  ['testBufferedFileReader.vala', 'BufferedFileReader.vala', 'FileFacts.vala', 'ImportMadeFiles.vala', 'BlockReader.vala',
   'ContentHash.vala', 'ImportResult.vala', 'ImportResultStubs.vala'],
  include_directories : [vapi_incdir, xxhash_incdir],
  vala_args : ['--pkg', 'xxh3'],
  c_args : ['-DGETTEXT_PACKAGE="shotwell"'],
  dependencies: [gee, gio, posix, gdk_pixbuf, threads_lib_dep])

test('buffered-file-reader', buffered_file_reader_test)

thumbnail_maker_test = executable('thumbnail-maker-test',
  ['testThumbnailMaker.vala', 'ThumbnailMaker.vala'],
  include_directories : vapi_incdir,
  vala_args : ['--pkg', 'jpeg-scaled'],
  dependencies : [gio, libjpeg, gdk_pixbuf],
  c_args : ['-DTEST_DATA_DIR="@0@"'.format(meson.current_source_dir())])

test('thumbnail-maker', thumbnail_maker_test)

import_pipeline_test = executable('import-pipeline-test',
  ['testImportPipeline.vala', 'ImportPipeline.vala', 'BufferedFileReader.vala', 'FileFacts.vala', 'ImportMadeFiles.vala', 'BlockReader.vala', 'ContentHash.vala'],
  include_directories : [vapi_incdir, xxhash_incdir],
  vala_args : ['--pkg', 'xxh3'],
  dependencies: [gee, gio, posix, threads_lib_dep])

test('import-pipeline', import_pipeline_test)

# not a test: a headless import made of the real parts of the v2 pipeline, to measure it (docs/import-pipeline-v2-plan.md)
import_v2_driver = executable('import-v2-driver',
  ['ImportV2Driver.vala', 'ImportPipeline.vala', 'JpegAnalyzer.vala', 'ThumbnailMaker.vala', 'BufferedFileReader.vala', 'FileFacts.vala', 'ImportMadeFiles.vala', 'BlockReader.vala', 'ContentHash.vala'],
  include_directories : [vapi_incdir, xxhash_incdir],
  vala_args : ['--pkg', 'xxh3', '--pkg', 'jpeg-scaled'],
  dependencies: [gee, gio, posix, sqlite, libjpeg, gdk_pixbuf, threads_lib_dep])

import_decision_test = executable('import-decision-test',
  ['testImportDecision.vala', 'ImportDecision.vala', 'ImportResult.vala', 'ImportResultStubs.vala', 'ContentHash.vala', 'BlockReader.vala'],
  include_directories : [vapi_incdir, xxhash_incdir],
  vala_args : ['--pkg', 'xxh3'],
  c_args : ['-DGETTEXT_PACKAGE="shotwell"'],
  dependencies: [gee, gio, posix, gdk_pixbuf])

test('import-decision', import_decision_test)

import_commit_test = executable('import-commit-test',
  ['testImportCommit.vala', 'ImportCommit.vala', 'ImportCommitStubs.vala', 'ImportDecision.vala', 'ImportIndex.vala',
   'ImportPipeline.vala', 'BufferedFileReader.vala', 'FileFacts.vala', 'ImportMadeFiles.vala', 'BlockReader.vala',
   'ContentHash.vala', 'ImportResult.vala', 'ImportResultStubs.vala'],
  include_directories : [vapi_incdir, xxhash_incdir],
  vala_args : ['--pkg', 'xxh3'],
  c_args : ['-DGETTEXT_PACKAGE="shotwell"'],
  dependencies: [gee, gio, posix, gdk_pixbuf, threads_lib_dep])

test('import-commit', import_commit_test)

import_list_test = executable('import-list-test',
  ['testImportList.vala', 'ImportList.vala', 'ImportListStubs.vala', 'BatchImportJob.vala', 'FolderWalk.vala',
   'RawJpegPairing.vala', 'UtilFile.vala', 'UtilFileStubs.vala', 'ImportResult.vala', 'ImportResultStubs.vala'],
  c_args : ['-DGETTEXT_PACKAGE="shotwell"'],
  dependencies: [gee, gio, gdk_pixbuf, threads_lib_dep])

test('import-list', import_list_test)

import_made_files_test = executable('import-made-files-test',
  ['testImportMadeFiles.vala', 'ImportMadeFiles.vala'],
  dependencies: [gee, gio])

test('import-made-files', import_made_files_test)

unique_unit_test = executable('unique-unit-test',
  ['testUniqueUnit.vala', 'UtilFile.vala', 'UtilFileStubs.vala'],
  dependencies: [gee, gio])

test('unique-unit', unique_unit_test)

import_journal_test = executable('import-journal-test',
  ['testImportJournal.vala', 'ImportJournal.vala'],
  dependencies: [gee, gio, posix])

test('import-journal', import_journal_test)

row_id_counter_test = executable('row-id-counter-test',
  ['testRowIdCounter.vala', 'RowIdCounter.vala'],
  dependencies: [gee, gio, sqlite, threads_lib_dep])

test('row-id-counter', row_id_counter_test)

import_index_test = executable('import-index-test',
  ['testImportIndex.vala', 'ImportIndex.vala'],
  dependencies: [gee, gio, threads_lib_dep])

test('import-index', import_index_test)

raw_jpeg_pairing_test = executable('raw-jpeg-pairing-test',
  ['testRawJpegPairing.vala', 'RawJpegPairing.vala', 'UtilFile.vala', 'UtilFileStubs.vala'],
  dependencies: [gee, gio])

test('raw-jpeg-pairing', raw_jpeg_pairing_test)

event_day_test = executable('event-day-test',
  ['testEventDay.vala', 'EventDay.vala'],
  dependencies: [gee, gio])

test('event-day', event_day_test, timeout : 600)

folder_walk_test = executable('folder-walk-test',
  ['testFolderWalk.vala', 'FolderWalk.vala'],
  dependencies: [gee, gio])

test('folder-walk', folder_walk_test)
if xvfb_run.found()
  sidebar_tree_env.set('GDK_BACKEND', 'x11')
  test('sidebar-tree', xvfb_run, args : ['-a', sidebar_tree_test], env : sidebar_tree_env,
       timeout : 900)
else
  test('sidebar-tree', sidebar_tree_test, env : sidebar_tree_env, timeout : 900)
endif
