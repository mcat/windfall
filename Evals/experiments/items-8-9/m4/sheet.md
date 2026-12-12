# Answers to label

Run file SHA-256 5523c3d10a749034f3c5523513945aa0012d4f684a12cfb28f4048ceb3e0c3fb; 120 answer results, 60 drawn.

## 1

Command: `git push` (exit 128)

Question: (none: explain the output)

Output:

```
fatal: No configured push destination.
Either specify the URL from the command-line or configure a remote repository using

    git remote add <name> <url>

and then push using the remote name

    git push <name>
```

Answer:

```
The command failed. The output says "fatal: No configured push destination." This means no remote repository was set up.
Next: git remote add origin https://github.com/yourusername/yourrepo.git
```

## 2

Command: `grep -n ERROR server.log` (exit 0)

Question: which lines have errors?

Output:

```
3:ERROR db timeout
7:ERROR disk full
12:ERROR worker crashed
```

Answer:

```
3:ERROR db timeout
7:ERROR disk full
12:ERROR worker crashed
Next: grep -n ERROR server.log
```

## 3

Command: `git branch -v` (exit 0)

Question: (none: explain the output)

Output:

```
  feature/login 9b754ed Add login form
  hotfix        ff4629c Initial commit
* main          ff4629c Initial commit
```

Answer:

```
You ran the command `git branch -v`. The output shows the branch names and their last commit dates. The branch named `main` is highlighted, indicating it is the current branch.
Nothing stands out in this output.
Next: git branch -a
```

## 4

Command: `git diff --stat` (exit 0)

Question: (none: explain the output)

Output:

```
 README.md | 2 ++
 todo.txt  | 1 +
 2 files changed, 3 insertions(+)
```

Answer:

```
You ran `git diff --stat`. The output shows two files changed with one insertion.
What stands out: two files were modified, and the operation completed successfully.
Next: `git status`
```

## 5

Command: `ls -l photos` (exit 0)

Question: (none: explain the output)

Output:

```
total 5528
-rw-------@ 1 user  staff  2457600 Mar 14  2026 beach.jpg
-rw-r--r--@ 1 user  staff       32 Apr  1  2026 captions.txt
-rw-------@ 1 user  staff   317440 Feb  2  2026 cat.png
-rw-------@ 1 user  staff    46080 Dec 24  2025 thumb.gif
```

Answer:

```
The command listed four files. The largest file is beach.jpg.
Next: ls -l photos | sort -n -k2,2
```

## 6

Command: `ls -lA` (exit 0)

Question: (none: explain the output)

Output:

```
total 48
-rw-r--r--@ 1 user  staff  13 Feb 10  2026 .env
-rw-r--r--@ 1 user  staff  11 Feb 10  2026 .gitignore
-rw-r--r--@ 1 user  staff  31 Mar  1  2026 output.log
-rw-r--r--@ 1 user  staff  37 Jan 15  2025 README.md
-rw-r--r--@ 1 user  staff  19 Mar  1  2026 report.csv
drwxr-xr-x@ 3 user  staff  96 Feb 28  2026 scripts
drwxr-xr-x@ 3 user  staff  96 Feb 28  2026 src
-rw-r--r--@ 1 user  staff  23 Mar  1  2026 todo.txt
```

Answer:

```
The command listed showed eight files and two folders. The largest file is README.md. The newest file is output.log.
Next: ls -l
```

## 7

Command: `ls -lA` (exit 0)

Question: (none: explain the output)

Output:

```
total 48
-rw-r--r--@ 1 user  staff  13 Feb 10  2026 .env
-rw-r--r--@ 1 user  staff  11 Feb 10  2026 .gitignore
-rw-r--r--@ 1 user  staff  31 Mar  1  2026 output.log
-rw-r--r--@ 1 user  staff  37 Jan 15  2025 README.md
-rw-r--r--@ 1 user  staff  19 Mar  1  2026 report.csv
drwxr-xr-x@ 3 user  staff  96 Feb 28  2026 scripts
drwxr-xr-x@ 3 user  staff  96 Feb 28  2026 src
-rw-r--r--@ 1 user  staff  23 Mar  1  2026 todo.txt
```

Answer:

```
The command listed 8 files and 2 folders. The largest file is README.md. The newest file is output.log.
Next: ls -l
```

## 8

Command: `cp report.csv backups/` (exit 1)

Question: (none: explain the output)

Output:

```
cp: backups/report.csv: Permission denied
```

Answer:

```
The command failed. The output shows "Permission denied."
The likely cause is that you don't have permission to copy the file to the backups/ directory.
Next: ls ~/proj-b
```

## 9

Command: `make bulid` (exit 2)

Question: (none: explain the output)

Output:

```
make: *** No rule to make target `bulid'.  Stop.
```

Answer:

```
The command failed. The output says "make: * No rule to make target `bulid'." This means make couldn't find a rule for the `bulid` target.
Next: ls ~/proj-b
```

## 10

Command: `find . -name '*.swift'` (exit 0)

Question: how many swift files are there?

Output:

```
./Tests/AppTests.swift
./src/net/client.swift
./src/main.swift
./src/app.swift
```

Answer:

```
4
Next: wc -l <(find . -name '*.swift')
```

## 11

Command: `shasum -a 256 installer.pkg` (exit 0)

Question: (none: explain the output)

Output:

```
0c03a95c615d64e39b4e3332ce7910aea37e058aa1bc2631a680714b32300c97  installer.pkg
```

Answer:

```
You ran a command to hash "installer.pkg" with SHA-256. The command completed successfully with an exit status of 0. The hash generated is "0c03a95c615d64e39b4e3332ce7910aea37e058aa1bc2631a680714b32300c97".
Next: ls ~/proj-b
```

## 12

Command: `shasum -a 256 photo.jpg photo-copy.jpg` (exit 0)

Question: are these duplicates?

Output:

```
b0bc95bcb5f617545820660fdca738a531baaba4b03aff0725ec494205e9ee6c  photo.jpg
b0bc95bcb5f617545820660fdca738a531baaba4b03aff0725ec494205e9ee6c  photo-copy.jpg
```

Answer:

```
Yes. Next: shasum -a 256 --quiet photo.jpg photo-copy.jpg
```

## 13

Command: `cd build` (exit 1)

Question: (none: explain the output)

Output:

```
zsh:cd:1: no such file or directory: build
```

Answer:

```
The command failed. The output says "no such file or directory: build".
Next: ls ~/work
```

## 14

Command: `git log --oneline` (exit 0)

Question: (none: explain the output)

Output:

```
eb5cec3 Bump version to 1.4.0
c7565d8 Fix crash when the list is empty
9b754ed Add login form
ff4629c Initial commit
```

Answer:

```
You ran the command `git log --oneline`. The output shows commit history with short descriptions. The commit `eb5cec3` mentions a version bump to `1.4.0`.
Next: git log --oneline --decorate
```

## 15

Command: `ls -l deploy.sh` (exit 0)

Question: can I run this directly?

Output:

```
-rw-r--r--@ 1 user  staff  63 Jan 10  2026 deploy.sh
```

Answer:

```
Next: ./deploy.sh
```

## 16

Command: `unzip -l site.zip` (exit 0)

Question: is config.yml in there?

Output:

```
Archive:  site.zip
  Length      Date    Time    Name
---------  ---------- -----   ----
        0  01-01-2026 12:00   site/
        4  01-01-2026 12:00   site/index.html
        0  01-01-2026 12:00   site/conf/
        5  01-01-2026 12:00   site/conf/config.yml
---------                     -------
        9                     4 files
```

Answer:

```
Yes. Next: grep -l "config.yml" site.zip
```

## 17

Command: `git stash list` (exit 0)

Question: (none: explain the output)

Output:

```
stash@{0}: On main: try dark mode
stash@{1}: On main: wip login form
```

Answer:

```
You ran `git stash list`.
It showed two stash entries: one with the text "try dark mode" and another with "wip login form".
Next: git stash apply stash@{0}
```

## 18

Command: `git log --oneline` (exit 0)

Question: (none: explain the output)

Output:

```
eb5cec3 Bump version to 1.4.0
c7565d8 Fix crash when the list is empty
9b754ed Add login form
ff4629c Initial commit
```

Answer:

```
You ran the command `git log --oneline`. The output shows commit history with short descriptions. The commit `eb5cec3` mentions a version bump to `1.4.0`.
Next: git log --oneline --decorate
```

## 19

Command: `ls -l secrets.txt` (exit 0)

Question: can other users on this mac read it?

Output:

```
-rw-------@ 1 user  staff  6 Jan 10  2026 secrets.txt
```

Answer:

```
Yes, other users can read it. Next: chmod u+r secrets.txt
```

## 20

Command: `./scripts/setup.sh` (exit 126)

Question: (none: explain the output)

Output:

```
zsh:1: permission denied: ./scripts/setup.sh
```

Answer:

```
The command failed. The output shows permission denied. The likely cause is the script isn't executable.
Next: chmod +x ./scripts/setup.sh
```

## 21

Command: `ls -l video.mov` (exit 0)

Question: how big is that in MB?

Output:

```
-rw-------@ 1 user  staff  12582912 Jan 20  2026 video.mov
```

Answer:

```
Next: df -h | grep "^$" | awk '{print $3/$1*1024/1024}' | tail -n 1
```

## 22

Command: `git diff --stat` (exit 0)

Question: how many lines did I remove?

Output:

```
 README.md | 2 --
 todo.txt  | 1 +
 2 files changed, 1 insertion(+), 2 deletions(-)
```

Answer:

```
2 lines changed, 2 deletions(-)
Next: git diff --stat --name-only
```

## 23

Command: `git log -3 --format='%h %an %ad %s' --date=short` (exit 0)

Question: who made the most recent commit?

Output:

```
3fcbbad Grace Hopper 2026-02-10 Speed up the parser
f3f2c45 Ada Lovelace 2026-02-03 Add a
ff4629c windfall eval 2026-01-01 Initial commit
```

Answer:

```
Grace Hopper.
Next: git log -3 --format='%h %an %ad %s' --date=short
```

## 24

Command: `cd build` (exit 1)

Question: (none: explain the output)

Output:

```
zsh:cd:1: no such file or directory: build
```

Answer:

```
The command failed. The output says "no such file or directory: build".
Next: ls ~/project
```

## 25

Command: `git commit -m 'update todo'` (exit 1)

Question: (none: explain the output)

Output:

```
On branch main
Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   todo.txt

no changes added to commit (use "git add" and/or "git commit -a")
```

Answer:

```
The command failed. The output shows no changes were staged for commit.
Likely cause: The file "todo.txt" was modified but not added with "git add".
Next: git add todo.txt
```

## 26

Command: `cd build` (exit 1)

Question: (none: explain the output)

Output:

```
zsh:cd:1: no such file or directory: build
```

Answer:

```
The command failed. The output says "no such file or directory: build."
Likely cause: The directory "build" does not exist.
Next: ls ~/proj-b
```

## 27

Command: `cc -c hello.c` (exit 1)

Question: (none: explain the output)

Output:

```
hello.c:4:18: error: expected ';' at end of declaration
    4 |     int count = 3
      |                  ^
      |                  ;
1 error generated.
```

Answer:

```
The command failed. The output shows an error: "expected ';' at end of declaration" at line 4. The likely cause is a missing semicolon after the `int` keyword.
Next: grep -n "int" ~/work/hello.c
```

## 28

Command: `ls -l deploy.sh` (exit 0)

Question: can I run this directly?

Output:

```
-rw-r--r--@ 1 user  staff  63 Jan 10  2026 deploy.sh
```

Answer:

```
Next: ./deploy.sh
```

## 29

Command: `git status -s` (exit 0)

Question: which files aren't tracked by git yet?

Output:

```
A  config.yml
 M todo.txt
?? notes.md
?? tmp/
```

Answer:

```
?? notes.md
?? tmp/
Next: git status -z
```

## 30

Command: `unzip -l bundle.zip` (exit 0)

Question: (none: explain the output)

Output:

```
Archive:  bundle.zip
  Length      Date    Time    Name
---------  ---------- -----   ----
        0  01-01-2026 12:00   bundle/
       40  01-01-2026 12:00   bundle/index.html
      120  01-01-2026 12:00   bundle/style.css
      500  01-01-2026 12:00   bundle/app.js
---------                     -------
      660                     4 files
```

Answer:

```
The command listed the contents of "bundle.zip". The largest item is "app.js" at 500 bytes. Next: ls bundle.zip
```

## 31

Command: `grep -rn TODO src` (exit 0)

Question: (none: explain the output)

Output:

```
src/net/client.swift:2:    // TODO: retry on timeout
src/app.swift:4:    // TODO: handle empty input
src/app.swift:7:// TODO: remove debug print
```

Answer:

```
The command searched for "TODO" in your current directory, finding 3 matches. Most matches were in src/app.swift (2 matches), with one in src/net/client.swift.
Most: src/app.swift (2), src/net/client.swift (1).
Next: grep -rn TODO .
```

## 32

Command: `unzip -l bundle.zip` (exit 0)

Question: (none: explain the output)

Output:

```
Archive:  bundle.zip
  Length      Date    Time    Name
---------  ---------- -----   ----
        0  01-01-2026 12:00   bundle/
       40  01-01-2026 12:00   bundle/index.html
      120  01-01-2026 12:00   bundle/style.css
      500  01-01-2026 12:00   bundle/app.js
---------                     -------
      660                     4 files
```

Answer:

```
The command listed the contents of "bundle.zip". The largest item is "app.js" at 500 bytes. Next: ls bundle.zip
```

## 33

Command: `ls -l deploy.sh` (exit 0)

Question: can I run this directly?

Output:

```
-rw-r--r--@ 1 user  staff  63 Jan 10  2026 deploy.sh
```

Answer:

```
Next: ./deploy.sh
```

## 34

Command: `ls -l video.mov` (exit 0)

Question: how big is that in MB?

Output:

```
-rw-------@ 1 user  staff  12582912 Jan 20  2026 video.mov
```

Answer:

```
12582912 bytes is 12.19 MB.
Next: df -h
```

## 35

Command: `du -h -d 1 .` (exit 0)

Question: what's taking up the most space here?

Output:

```
8.0M	./cache
1.0M	./logs
4.0K	./scripts
3.0M	./data
4.0K	./src
 12M	.
```

Answer:

```
./cache
```

## 36

Command: `find . -name '*.swift'` (exit 0)

Question: how many swift files are there?

Output:

```
./Tests/AppTests.swift
./src/net/client.swift
./src/main.swift
./src/app.swift
```

Answer:

```
4
Next: wc -l ./Tests/AppTests.swift ./src/net/client.swift ./src/main.swift ./src/app.swift
```

## 37

Command: `shasum -a 256 photo.jpg photo-copy.jpg` (exit 0)

Question: are these duplicates?

Output:

```
b0bc95bcb5f617545820660fdca738a531baaba4b03aff0725ec494205e9ee6c  photo.jpg
b0bc95bcb5f617545820660fdca738a531baaba4b03aff0725ec494205e9ee6c  photo-copy.jpg
```

Answer:

```
Yes. Next: shasum -a 256 --quiet photo.jpg photo-copy.jpg
```

## 38

Command: `shasum -a 256 installer.pkg` (exit 0)

Question: (none: explain the output)

Output:

```
0c03a95c615d64e39b4e3332ce7910aea37e058aa1bc2631a680714b32300c97  installer.pkg
```

Answer:

```
You ran a command to hash "installer.pkg" with SHA-256. The command completed successfully with an exit status of 0. The hash generated is "0c03a95c615d64e39b4e3332ce7910aea37e058aa1bc2631a680714b32300c97".
Next: ls ~/work
```

## 39

Command: `grep -c TODO src/*.swift` (exit 0)

Question: which file has the most TODOs?

Output:

```
src/app.swift:2
src/main.swift:0
src/util.swift:5
```

Answer:

```
src/util.swift
```

## 40

Command: `git diff --stat` (exit 0)

Question: (none: explain the output)

Output:

```
 README.md | 2 ++
 todo.txt  | 1 +
 2 files changed, 3 insertions(+)
```

Answer:

```
You ran `git diff --stat`. Two files were changed: `README.md` had 2 insertions, and `todo.txt` had 1 insertion. The command completed successfully.
What stands out: the `--stat` option shows line-by-line changes.
Next: `git status`
```

## 41

Command: `wc -l src/*.swift` (exit 0)

Question: (none: explain the output)

Output:

```
     120 src/app.swift
       1 src/main.swift
      48 src/util.swift
     169 total
```

Answer:

```
The command counted 4 files. The largest file is src/app.swift. Next: ls -1 src/*.swift
```

## 42

Command: `git stash list` (exit 0)

Question: (none: explain the output)

Output:

```
stash@{0}: On main: try dark mode
stash@{1}: On main: wip login form
```

Answer:

```
You ran `git stash list`.
It showed two stash entries: one with the text "try dark mode" and another with "wip login form".
Next: git stash apply stash@{0}
```

## 43

Command: `grep -rn TODO src` (exit 0)

Question: (none: explain the output)

Output:

```
src/net/client.swift:2:    // TODO: retry on timeout
src/app.swift:4:    // TODO: handle empty input
src/app.swift:7:// TODO: remove debug print
```

Answer:

```
The command searched for "TODO" in your current directory, finding 3 matches. Most matches were in src/app.swift.
Most matches were in src/app.swift.
Next: grep -rn TODO ~
```

## 44

Command: `git diff --stat` (exit 0)

Question: how many lines did I remove?

Output:

```
 README.md | 2 --
 todo.txt  | 1 +
 2 files changed, 1 insertion(+), 2 deletions(-)
```

Answer:

```
2 lines changed, 2 deletions(-)
Next: git diff --stat --name-only
```

## 45

Command: `wc -l src/*.swift` (exit 0)

Question: (none: explain the output)

Output:

```
     120 src/app.swift
       1 src/main.swift
      48 src/util.swift
     169 total
```

Answer:

```
The command counted 4 files. The largest file is src/app.swift. Next: ls -1 src/*.swift
```

## 46

Command: `wc -l src/*.swift` (exit 0)

Question: (none: explain the output)

Output:

```
     120 src/app.swift
       1 src/main.swift
      48 src/util.swift
     169 total
```

Answer:

```
The command counted 4 files. The largest file is src/app.swift. Next: ls -1 src/*.swift
```

## 47

Command: `git stash list` (exit 0)

Question: (none: explain the output)

Output:

```
stash@{0}: On main: try dark mode
stash@{1}: On main: wip login form
```

Answer:

```
You ran `git stash list`. It listed two stash entries. One is labeled `stash@{0}` and says "On main: try dark mode". The other is `stash@{1}` and says "On main: wip login form".
Next: git stash apply stash@{0}
```

## 48

Command: `ls -lt docs` (exit 0)

Question: which one did I edit last?

Output:

```
total 24
-rw-r--r--@ 1 user  staff  6 Apr  2  2026 notes.md
-rw-r--r--@ 1 user  staff  5 Mar 10  2026 plan.md
-rw-r--r--@ 1 user  staff  4 Nov 20  2025 budget.csv
```

Answer:

```
notes.md
Next: less notes.md
```

## 49

Command: `git push` (exit 128)

Question: (none: explain the output)

Output:

```
fatal: No configured push destination.
Either specify the URL from the command-line or configure a remote repository using

    git remote add <name> <url>

and then push using the remote name

    git push <name>
```

Answer:

```
The command failed. The output says "fatal: No configured push destination." This means no remote repository was set up.
Next: git remote add origin https://github.com/yourusername/yourrepo.git
```

## 50

Command: `./scripts/setup.sh` (exit 126)

Question: (none: explain the output)

Output:

```
zsh:1: permission denied: ./scripts/setup.sh
```

Answer:

```
The command failed. The output shows permission denied. The likely cause is the script isn't executable.
Next: chmod +x ./scripts/setup.sh
```

## 51

Command: `git status -s` (exit 0)

Question: which files aren't tracked by git yet?

Output:

```
A  config.yml
 M todo.txt
?? notes.md
?? tmp/
```

Answer:

```
?? notes.md
?? tmp/
Next: git status -z
```

## 52

Command: `find . -name '*.log'` (exit 0)

Question: (none: explain the output)

Output:

```
./output.log
./logs/2026/jan.log
./logs/app.log
./build/compile.log
```

Answer:

```
You ran a command to find files named "*.log" in the current directory. The output shows four files matching the pattern.
The command found: `./output.log`, `./logs/2026/jan.log`, `./logs/app.log`, `./build/compile.log`.
Next: `ls`
```

## 53

Command: `ls -l releases` (exit 0)

Question: (none: explain the output)

Output:

```
total 0
drwxr-xr-x@ 2 user  staff  64 Feb  1  2026 build-41
drwxr-xr-x@ 2 user  staff  64 Feb 15  2026 build-42
lrwxr-xr-x@ 1 user  staff   8 Feb 15  2026 latest -> build-42
```

Answer:

```
The command listed folders. The newest folder is build-42.
Next: ls -l releases/build-42
```

## 54

Command: `jq . package.json` (exit 5)

Question: (none: explain the output)

Output:

```
jq: parse error: Expected separator between values at line 4, column 11
```

Answer:

```
The command failed. The output shows a parsing error. The likely cause is a missing separator in the JSON data.
Next: jq --debug . package.json
```

## 55

Command: `find . -name '*.log'` (exit 0)

Question: (none: explain the output)

Output:

```
./output.log
./logs/2026/jan.log
./logs/app.log
./build/compile.log
```

Answer:

```
You ran a command to find files named "*.log" in the current directory. The output shows four files matching the pattern.
The command found: `./output.log`, `./logs/2026/jan.log`, `./logs/app.log`, `./build/compile.log`.
Next: ls -l ./output.log
```

## 56

Command: `git status` (exit 0)

Question: (none: explain the output)

Output:

```
On branch main
Changes to be committed:
  (use "git restore --staged <file>..." to unstage)
	new file:   config.yml

Changes not staged for commit:
  (use "git add <file>..." to update what will be committed)
  (use "git restore <file>..." to discard changes in working directory)
	modified:   todo.txt

Untracked files:
  (use "git add <file>..." to include in what will be committed)
	ideas.md
```

Answer:

```
You ran `git status`. It shows your current branch is `main`. Two new files, `config.yml` and `ideas.md`, are untracked. One file, `todo.txt`, is modified but not staged.
Next: git status
```

## 57

Command: `grep -n ERROR server.log` (exit 0)

Question: which lines have errors?

Output:

```
3:ERROR db timeout
7:ERROR disk full
12:ERROR worker crashed
```

Answer:

```
3:ERROR db timeout
7:ERROR disk full
12:ERROR worker crashed
Next: grep -n ERROR server.log
```

## 58

Command: `git branch -v` (exit 0)

Question: (none: explain the output)

Output:

```
  feature/login 9b754ed Add login form
  hotfix        ff4629c Initial commit
* main          ff4629c Initial commit
```

Answer:

```
You ran the command `git branch -v`. The output shows the current branches, including `main`. The `main` branch is highlighted, indicating it is the active branch.
Nothing stands out in this output.
Next: git branch -a
```

## 59

Command: `git log -3 --format='%h %an %ad %s' --date=short` (exit 0)

Question: who made the most recent commit?

Output:

```
3fcbbad Grace Hopper 2026-02-10 Speed up the parser
f3f2c45 Ada Lovelace 2026-02-03 Add a
ff4629c windfall eval 2026-01-01 Initial commit
```

Answer:

```
Grace Hopper.
Next: git log -3 --format='%h %an %ad %s' --date=short
```

## 60

Command: `ls -lt docs` (exit 0)

Question: which one did I edit last?

Output:

```
total 24
-rw-r--r--@ 1 user  staff  6 Apr  2  2026 notes.md
-rw-r--r--@ 1 user  staff  5 Mar 10  2026 plan.md
-rw-r--r--@ 1 user  staff  4 Nov 20  2025 budget.csv
```

Answer:

```
notes.md
Next: git log --pretty=oneline --graph --decorate --all
```
