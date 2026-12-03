/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Which files of an import are a RAW file and its JPEG from the camera. A RAW file and a JPEG are a pair when
// they are in the same folder and have the same name without the extension (IMG_0001.CR2 and IMG_0001.JPG);
// the pair is imported as one photo that has the JPEG as the development that the camera made.
//
// A name is ambiguous when its folder has more than one RAW file or more than one JPEG of it (IMG_1.CR2, IMG_1.JPG
// and IMG_1.JPEG): nothing in the names says which JPEG the camera made with the RAW file, and a wrong guess would
// hide a JPEG inside a photo that is not its own. None of the files of an ambiguous name is paired; each is a file of
// its own.
//
// This is a function of the names only, so that every source of files (a folder, a list of files given to the
// import, a camera) pairs them in the same way, and so that it is tested alone. The import's listing pairs the
// files of every source with it (ImportList.find_pairs()), and the camera's page shows the pairs it gives.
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
    
    // Finds the pairs among `paths` (full paths of files). `ambiguous` gets the folder and name (without the
    // extension) of each name that is not paired because it is ambiguous, for the caller to report.
    //
    // Returns, for each RAW file that has a JPEG, the index in `paths` of the RAW file and of its JPEG.
    public static Gee.Map<int, int> find_pairs(Gee.List<string> paths, ExtensionTest is_raw, ExtensionTest is_jpeg,
        Gee.List<string>? ambiguous = null) {
        // the RAW files and the JPEGs of each folder and name, in the order of `paths`
        Gee.HashMap<string, Gee.ArrayList<int>> raws = new Gee.HashMap<string, Gee.ArrayList<int>>();
        Gee.HashMap<string, Gee.ArrayList<int>> jpegs = new Gee.HashMap<string, Gee.ArrayList<int>>();
        Gee.ArrayList<string> names = new Gee.ArrayList<string>();
        for (int ctr = 0; ctr < paths.size; ctr++) {
            string basename = Path.get_basename(paths.get(ctr));
            string? extension = get_extension(basename);
            if (extension == null)
                continue;
            
            Gee.HashMap<string, Gee.ArrayList<int>> kind;
            if (is_raw(extension))
                kind = raws;
            else if (is_jpeg(extension))
                kind = jpegs;
            else
                continue;
            
            string name = Path.build_filename(Path.get_dirname(paths.get(ctr)), get_stem(basename));
            if (!raws.has_key(name) && !jpegs.has_key(name))
                names.add(name);
            if (!kind.has_key(name))
                kind.set(name, new Gee.ArrayList<int>());
            kind.get(name).add(ctr);
        }
        
        Gee.HashMap<int, int> pairs = new Gee.HashMap<int, int>();
        foreach (string name in names) {
            Gee.ArrayList<int>? raw = raws.get(name);
            Gee.ArrayList<int>? jpeg = jpegs.get(name);
            if (raw == null || jpeg == null)
                continue;
            
            if (raw.size == 1 && jpeg.size == 1)
                pairs.set(raw.get(0), jpeg.get(0));
            else if (ambiguous != null)
                ambiguous.add(name);
        }
        
        return pairs;
    }
}
