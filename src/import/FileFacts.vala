/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What the import knows about one file, made once by the reader and read by every stage after it
// (docs/import-pipeline-design.md, P3). It replaces the objects that carried the same facts from one
// stage to the next, each with a different subset: the work of the feeder, the prepared file, the
// parameters of the import, the sniffer's detected information.
//
// The bytes of the file stay in `contents` until the file is imported or dropped, so that the hash, the
// metadata, the decode and the copy into the library are all made from the one read of the file. They
// are counted in a ByteBudget through `hold`, which is why a file must be dropped with release(), or
// by freeing the object: the budget is given back exactly once either way.
public class FileFacts {
    // the position of the file in the enumeration of the import; the results are put back in this order
    public int64 sequence;
    public string path;
    public int64 size;
    // the modification time in seconds since the epoch, as stat() has it
    public int64 mtime;
    public ContentHashes hashes;
    // the whole file; null once released
    public Bytes? contents;
    public BudgetHold? hold;
    // what the source of the file gave with it (ImportItem.source_data); the stages know what it is
    public Object? source_data = null;
    // the file that goes with it, read with it (the JPEG of a RAW+JPEG pair); its bytes are in `hold` too
    public FileFacts? associated = null;
    
    public FileFacts(int64 sequence, string path, int64 size, int64 mtime, ContentHashes hashes,
        Bytes contents, BudgetHold? hold = null) {
        this.sequence = sequence;
        this.path = path;
        this.size = size;
        this.mtime = mtime;
        this.hashes = hashes;
        this.contents = contents;
        this.hold = hold;
    }
    
    // Lets go of the bytes and gives back what they hold in the budget. Safe to call more than once.
    public void release() {
        contents = null;
        if (associated != null)
            associated.release();
        if (hold != null)
            hold.release();
    }
}
