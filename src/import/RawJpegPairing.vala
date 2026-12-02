/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Which files of an import are a RAW file and its JPEG from the camera. A RAW file and a JPEG are a pair when
// they are in the same folder and have the same name without the extension (IMG_0001.CR2 and IMG_0001.JPG);
// the pair is imported as one photo that has the JPEG as the development that the camera made.
//
// This is a function of the names only, so that every source of files (a folder, a list of files given to
// the import, a camera) pairs them in the same way, and so that it is tested alone.
public class RawJpegPairing {
    public delegate bool ExtensionTest(string extension);
    
    // The extension of a file name, without the dot; null if it has none (a name that only begins with a dot
    // has none either)
    public static string? get_extension(string basename) {
        int offset = basename.last_index_of_char('.');
        
        return (offset <= 0) ? null : basename.substring(offset + 1);
    }
    
    private static string get_stem(string basename) {
        int offset = basename.last_index_of_char('.');
        
        return (offset <= 0) ? basename : basename.substring(0, offset);
    }
    
    // Finds the pairs among `paths` (full paths of files). The files are looked at in the order that `compare`
    // gives to their paths, so that the files of one name are next to each other; a RAW file is paired with the
    // JPEG just before it, or else with the one just after it, if that is in its folder and has its name. A
    // JPEG is the pair of one RAW file only (the first that wants it).
    //
    // Returns, for each RAW file that has a JPEG, the index in `paths` of the RAW file and of its JPEG.
    public static Gee.Map<int, int> find_pairs(Gee.List<string> paths, ExtensionTest is_raw,
        ExtensionTest is_jpeg, CompareDataFunc<string> compare) {
        int count = paths.size;
        int[] order = new int[count];
        for (int ctr = 0; ctr < count; ctr++)
            order[ctr] = ctr;
        
        // a stable sort of the indexes by path
        Gee.ArrayList<int> sorted = new Gee.ArrayList<int>();
        foreach (int index in order)
            sorted.add(index);
        sorted.sort((a, b) => {
            int result = compare(paths.get(a), paths.get(b));
            
            return (result != 0) ? result : a - b;
        });
        
        Gee.HashMap<int, int> pairs = new Gee.HashMap<int, int>();
        Gee.HashSet<int> taken = new Gee.HashSet<int>();
        for (int ctr = 0; ctr < count; ctr++) {
            int raw = sorted.get(ctr);
            string? extension = get_extension(Path.get_basename(paths.get(raw)));
            if (extension == null || !is_raw(extension))
                continue;
            
            if (ctr > 0 && is_pair(paths, raw, sorted.get(ctr - 1), is_jpeg)
                && !taken.contains(sorted.get(ctr - 1))) {
                pairs.set(raw, sorted.get(ctr - 1));
                taken.add(sorted.get(ctr - 1));
            } else if (ctr < count - 1 && is_pair(paths, raw, sorted.get(ctr + 1), is_jpeg)
                && !taken.contains(sorted.get(ctr + 1))) {
                pairs.set(raw, sorted.get(ctr + 1));
                taken.add(sorted.get(ctr + 1));
            }
        }
        
        return pairs;
    }
    
    private static bool is_pair(Gee.List<string> paths, int raw, int maybe_jpeg, ExtensionTest is_jpeg) {
        string raw_path = paths.get(raw);
        string other_path = paths.get(maybe_jpeg);
        if (Path.get_dirname(raw_path) != Path.get_dirname(other_path))
            return false;
        
        string raw_name = Path.get_basename(raw_path);
        string other_name = Path.get_basename(other_path);
        string? other_extension = get_extension(other_name);
        if (other_extension == null || !is_jpeg(other_extension))
            return false;
        
        return get_stem(raw_name) == get_stem(other_name);
    }
}
