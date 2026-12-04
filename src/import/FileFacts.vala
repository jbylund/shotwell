/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What the import knows about one file, read once and read by every stage after it
// (docs/import-pipeline-design.md, P3). It replaces the objects that carried the same facts from one
// stage to the next, each with a different subset: the work of the feeder, the prepared file, the
// parameters of the import, the sniffer's detected information.
//
// The bytes of the file stay in `contents` until the file is imported or dropped, so that the hash, the
// metadata, the decode and the copy into the library are all made from the one read of the file. They
// are counted in a ByteBudget through `hold`, which is why a file must be dropped with release(), or
// by freeing the object: the budget is given back exactly once either way. The hold of a unit's bytes (the RAW
// file and its JPEG) is in the facts of its first member.
//
// The reader makes the facts of a file that is there. A download's are made by the prepare function of its item,
// which has its bytes, and are hashed by the reader: until then `hashes` is null, and nothing reads them.
//
// The path and the place of the file in the order of the import are the item's (ImportItem), which holds the facts.
public class FileFacts {
    public int64 size;
    // the modification time in seconds since the epoch, as stat() has it
    public int64 mtime;
    public ContentHashes? hashes;
    // the whole file; null once released
    public Bytes? contents;
    public BudgetHold? hold;
    
    public FileFacts(int64 size, int64 mtime, ContentHashes? hashes, Bytes contents, BudgetHold? hold = null) {
        this.size = size;
        this.mtime = mtime;
        this.hashes = hashes;
        this.contents = contents;
        this.hold = hold;
    }
    
    // The facts of a download, before the reader hashes them; it has no modification time
    public FileFacts.downloaded(Bytes contents, BudgetHold? hold) {
        this(contents.length, 0, null, contents, hold);
    }
    
    // Lets go of the bytes and gives back what they hold in the budget. Safe to call more than once.
    public void release() {
        contents = null;
        if (hold != null)
            hold.release();
    }
}
