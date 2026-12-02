# Makes N unique JPEGs under /camera/DCIM/100TEST from one source file. Runs in the bench image.
#   camera-corpus.py SRC N
import datetime, os, shutil, subprocess, sys
src, n = sys.argv[1], int(sys.argv[2])
dest = "/camera/DCIM/100TEST"
shutil.rmtree("/camera/DCIM", ignore_errors=True)
os.makedirs(dest)
base = datetime.datetime(2025, 6, 1, 8, 0, 0)
for i in range(1, n + 1):
    path = "%s/IMG_%04d.JPG" % (dest, i)
    shutil.copyfile(src, path)
    stamp = (base + datetime.timedelta(seconds=7 * i)).strftime("%Y:%m:%d %H:%M:%S")
    subprocess.run(["exiv2", "-M", "set Exif.Photo.ImageUniqueID cam%08d" % i,
                    "-M", "set Exif.Photo.DateTimeOriginal " + stamp,
                    "-M", "set Exif.Photo.DateTimeDigitized " + stamp,
                    "-M", "set Exif.Image.DateTime " + stamp, path], check=True)
print("made", n, "files,", subprocess.run(["du", "-sh", "/camera/DCIM"], capture_output=True, text=True).stdout.split()[0])
