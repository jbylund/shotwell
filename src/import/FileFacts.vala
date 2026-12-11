/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What the import knows about one file, read once and used by every stage after it
// (docs/import-pipeline-design.md, P3).
//
// The bytes stay in `contents` until the file is imported or dropped. They are counted in a ByteBudget
// through `hold`, so a file must be dropped with release() or by freeing the object: the budget is given
// back exactly once either way. The hold of a unit's bytes (a RAW file and its JPEG) is in the facts of
// its first member. Until the reader hashes a download, `hashes` is null.
//
// A file above the size the pipeline holds in memory is streamed (P1): its bytes are in `copy`, or only in
// the file itself if it is not copied, and `contents` is null until the analysis maps the file. The names
// claimed for its unit, and their record, go with the first member's facts until the write takes them;
// release() deletes them if it does not.
public class FileFacts {
    public int64 size;
    public int64 mtime;
    public ContentHashes? hashes;
    // the whole file; null once released
    public Bytes? contents;
    public BudgetHold? hold;
    public File? copy = null;
    private File[]? claimed = null;
    private ImportMadeFiles? claim = null;
    
    public FileFacts(int64 size, int64 mtime, ContentHashes? hashes, Bytes? contents, BudgetHold? hold = null) {
        this.size = size;
        this.mtime = mtime;
        this.hashes = hashes;
        this.contents = contents;
        this.hold = hold;
    }
    
    public FileFacts.downloaded(Bytes contents, BudgetHold? hold) {
        this(contents.length, 0, null, contents, hold);
    }
    
    public FileFacts.downloaded_to(File copy, BudgetHold? hold) throws Error {
        this(copy.query_info(FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE).get_size(), 0, null, null, hold);
        this.copy = copy;
    }
    
    public void set_claim(File[] claimed, ImportMadeFiles claim) {
        this.claimed = claimed;
        this.claim = claim;
    }
    
    public File[]? get_claimed() {
        return claimed;
    }
    
    public ImportMadeFiles? take_claim(out File[]? names) {
        names = (owned) claimed;
        ImportMadeFiles? taken = (owned) claim;
        claimed = null;
        
        return taken;
    }
    
    // Safe to call more than once.
    public void release() {
        contents = null;
        if (hold != null)
            hold.release();
        File[]? names;
        ImportMadeFiles? unclaimed = take_claim(out names);
        if (unclaimed != null)
            unclaimed.undo();
    }
}
