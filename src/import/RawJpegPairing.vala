/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Which files of an import are a RAW file and its JPEG from the camera. They are a pair when they are in the
// same folder and have the same name without the extension (IMG_0001.CR2 and IMG_0001.JPG). The pair is
// imported as one photo that has the JPEG as the development that the camera made.
//
// A name is ambiguous when its folder has more than one RAW file or more than one JPEG of it: nothing says
// which JPEG the camera made, and a wrong guess would hide a JPEG inside a photo that is not its own. No file
// of an ambiguous name is paired.
//
// This is a function of the names only, so that every source of files pairs them in the same way and it is
// tested alone (ImportList.find_pairs() uses it).
public class RawJpegPairing {
    public delegate bool ExtensionTest(string extension);
    
    // Returns, for each RAW file that has a JPEG, the index in `paths` of the RAW file and of its JPEG.
    // `ambiguous` gets the folder and name (without the extension) of each ambiguous name, for the caller to report.
    public static Gee.Map<int, int> find_pairs(Gee.List<string> paths, ExtensionTest is_raw, ExtensionTest is_jpeg,
        Gee.List<string>? ambiguous = null) {
        Gee.HashMap<string, Gee.ArrayList<int>> raws = new Gee.HashMap<string, Gee.ArrayList<int>>();
        Gee.HashMap<string, Gee.ArrayList<int>> jpegs = new Gee.HashMap<string, Gee.ArrayList<int>>();
        Gee.ArrayList<string> names = new Gee.ArrayList<string>();
        for (int ctr = 0; ctr < paths.size; ctr++) {
            string stem;
            string? extension;
            disassemble_filename(Path.get_basename(paths.get(ctr)), out stem, out extension);
            if (extension == null)
                continue;
            
            Gee.HashMap<string, Gee.ArrayList<int>> kind;
            if (is_raw(extension))
                kind = raws;
            else if (is_jpeg(extension))
                kind = jpegs;
            else
                continue;
            
            string name = Path.build_filename(Path.get_dirname(paths.get(ctr)), stem);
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
