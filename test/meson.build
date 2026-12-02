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
                                'jfif/SvgSupport.vala',
                                'jfif/KeyValueMap.vala',
                                'jfif/Dimensions.vala',
                                'jfif/string.vala',
                                'jfif/file.vala',
                                'jfif/util_core-stub.vala',
                                'jfif/ProgressMonitor-stub.vala',
                                'jfif/PhotoMetadata-stub.vala',
                                'jfif/PhotoFileFormat-jfifstub.vala',
                                'jfif/util_image-stub.vala'],
                               dependencies : [gio, gee, gtk, gexiv2, math, glycin],
                               c_args : ['-DTEST_DATA_DIR="@0@"'.format(meson.current_source_dir())]
                             )

sorted_list_test = executable('sorted-list-test',
                              ['SortedList-Test.vala', 'SortedList.vala'],
                              dependencies : [gee, gio])

data_collection_test = executable('data-collection-test',
                                  ['DataCollection-Test.vala',
                                   'core/DataCollection.vala',
                                   'core/DataObject.vala',
                                   'core/DataSet.vala',
                                   'core/Alteration.vala',
                                   'SortedList.vala'],
                                  dependencies : [gee, gio])

regexp_replace_test = executable('regexp-replace-test',
                                 ['RegexpReplace.vala', 'DatabaseTable.vala'],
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
test('sorted-list', sorted_list_test)
test('data-collection', data_collection_test)
test('regexp-replace', regexp_replace_test)
test('asyncable-background-job', asyncable_background_job_test)
if xvfb_run.found()
  sidebar_tree_env.set('GDK_BACKEND', 'x11')
  test('sidebar-tree', xvfb_run, args : ['-a', sidebar_tree_test], env : sidebar_tree_env,
       timeout : 900)
else
  test('sidebar-tree', sidebar_tree_test, env : sidebar_tree_env, timeout : 900)
endif
