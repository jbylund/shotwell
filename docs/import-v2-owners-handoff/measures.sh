#!/bin/bash
# measures.sh [DIR]: the measures of the owners goal's "What is there now", by grep
cd "${1:-$HOME/scratch/shotwell-owners}"
c() { printf "%-62s %s\n" "$1" "$2"; }
c "ImportRequest: fields" "$(awk '/^public class ImportRequest/,/^}/' src/import/LibraryImportStages.vala | grep -c -E '^    (public|private|internal) [A-Za-z<>?.]+ [a-z_]+( = [^;]+)?;$')"
c "writes into a request's fields outside its class (request.X =)" "$(git grep -h -E 'request\.[a-z_]+ = ' -- src | grep -vc '==')"
c "  of them in write() (LibraryImportStages)" "$(git grep -h -E 'request\.[a-z_]+ = ' -- src/import/LibraryImportStages.vala | grep -vc '==')"
c "casts back to the request" "$(git grep -h -E '\(ImportRequest\)|as ImportRequest' -- src | wc -l | tr -d ' ')"
c "records of written files (made / written)" "$(git grep -h -c -E 'request\.made\.add|made\.add\(' -- src | paste -sd+ - | bc) made.add, $(git grep -h -E 'written\.add\(' -- src | wc -l | tr -d ' ') written.add"
c "kind/format tests in BatchImport.vala" "$(grep -c -E 'PhotoFileFormat|get_by_file_extension|VideoReader|is_supported_video|is_file_image|is_file_supported' src/BatchImport.vala)"
c "kind/format tests in src/import/" "$(git grep -h -E 'PhotoFileFormat\.|get_by_file_extension|is_supported_video|is_file_image|is_file_supported|is_video' -- src/import | wc -l | tr -d ' ')"
c "pairing functions" "$(git grep -h -E 'find_pairs\(Gee|void pair_lazy_jobs|PhotoImportSource\? pair_up\(' -- src | wc -l | tr -d ' ')"
c "library writers in LibraryFiles.vala" "$(grep -c -E '^public File\?? (write_bytes|write_download|write_download_next_to|duplicate|write_unit|write)\(' src/LibraryFiles.vala)"
c "BatchImport.vala lines" "$(wc -l < src/BatchImport.vala | tr -d ' ')"
c "src/import lines" "$(git ls-files src/import | xargs cat | wc -l | tr -d ' ')"
