///|
using @sh {type Step, type Text}

///|
async fn demo(shell : @sh.Shell) -> Unit {
  let dir = @fs.tmpdir(prefix="moonsh-bundle")
  defer @fs.remove(dir, recursive=true)
  let sh = shell.at(dir)
  let files = ["guide.txt", "release notes.txt"]
  @fs.write_text(dir + "/" + files[0], "Getting started\n")
  @fs.write_text(dir + "/" + files[1], "What's new\n")

  let archive = "docs bundle.tar"
  let manifest = archive + ".sha256"
  async fn write_checksum() -> Unit {
    let Text(sum) = sh <+ "sha256sum -- \{archive}"
    @fs.write_text(dir + "/" + manifest, sum)
  }

  let Step(pack) = sh <+ "tar -cf \{archive} -- \{files}"
  let Step(list) = sh <+ "tar -tf \{archive}"
  let Step(hash) = sh[write_checksum]
  let Step(verify) = sh <+ "sha256sum -c \{manifest}"
  let plan = pack + (list & hash) + verify
  println(plan.preview())
  let @sh.Run = sh[plan]
}

///|
async fn main {
  @sh.script <| demo
}
