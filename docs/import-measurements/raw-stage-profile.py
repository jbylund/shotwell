import sys, re, collections
# one sample = a block of lines separated by a blank line; classify by the outermost-to-innermost frames present
stages = [
 ('analysis (PhotoAnalyzer, JPEG)', ['photo_analyzer', 'jpeg_analyzer', 'thumbnail_maker']),
 ('copy into library (write_bytes/duplicate)', ['library_files_write_bytes', 'library_files_duplicate']),
 ('RAW development: libraw unpack', ['raw_developer_develop', 'LibRaw::unpack()']),
 ('RAW development: libraw process/mem_image', ['raw_developer_develop', 'LibRaw::dcraw_']),
 ('RAW development: JPEG encode (glycin writer)', ['raw_developer_develop', 'gly_creator', 'glycin']),
 ('RAW development: metadata write (exiv2 save)', ['raw_developer_develop', 'gexiv2_metadata_save']),
 ('RAW development: other', ['raw_developer_develop']),
 ('RAW thumbnails: libraw unpack/process (full decode)', ['generate_master_thumbnails_for_import', 'LibRaw::unpack()']),
 ('RAW thumbnails: libraw other', ['generate_master_thumbnails_for_import', 'LibRaw']),
 ('thumbnails (RAW preview JPEG decode, scale, rotate)', ['generate_master_thumbnails_for_import']),
 ('pair thumbnails: pixbuf scale', ['prepare_pair_thumbnails_for_import', 'gdk_pixbuf_scale']),
 ('pair thumbnails: other', ['prepare_pair_thumbnails_for_import']),
 ('sniff/metadata (prepare_for_import)', ['photo_prepare_for_import']),
 ('read developed backing (pair JPEG)', ['read_developed_backing_photo']),
 ('other in write()', ['library_import_stages_real_write']),
 ('other in analyze()', ['library_import_stages_real_analyze']),
]
counts = collections.Counter(); total = 0
block = []
def flush():
    global total
    if not block: return
    total += 1
    text = '\n'.join(block)
    for name, keys in stages:
        # all keys must appear; later (inner) keys must come after outer in the stack, but presence is enough here
        if all(k in text for k in keys):
            counts[name] += 1; return
    counts['(not in a stage: idle wait, kernel, glycin client, thread start)'] += 1
for line in open(sys.argv[1]):
    if line.strip() == '':
        flush(); block = []
    else:
        block.append(line.strip())
flush()
print('samples of import-work threads:', total)
for name, n in counts.most_common():
    print('%6.1f%%  %s' % (100.0 * n / total, name))
