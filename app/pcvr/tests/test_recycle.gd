extends SceneTree
# Deleted files keep their own name in the Recycle Bin, and nothing is ever
# erased. Uses new files in one new folder, then clears its own bin entries.
const Ops := preload("res://pcvr/file_operations.gd")
var checks := 0
var failures := 0

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_RECYCLE "+label)

func powershell(script: String) -> String:
	# Engine pipes use the system code page, so pass both directions as base64.
	var whole := "$ProgressPreference='SilentlyContinue';$r=(&{"+script+"}) -join \"`n\";[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($r))"
	var out := []
	OS.execute("powershell.exe",["-NoProfile","-EncodedCommand",Marshalls.raw_to_base64(whole.to_utf16_buffer())],out)
	var text := str(out[0]).strip_edges() if out else ""
	return Marshalls.base64_to_utf8(text) if not text.is_empty() else ""

func make(path: String,text := "Thru3D recycle test") -> void:
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string(text)
	file.close()

func _initialize() -> void:
	var client: Object = ClassDB.instantiate("PcvrStorage")
	var folder := OS.get_user_data_dir().path_join("recycle-"+Crypto.new().generate_random_bytes(8).hex_encode())
	DirAccess.make_dir_recursive_absolute(folder)
	var native := folder.replace("/","\\")
	var allowed := func(): return true

	var movie := folder.path_join("电影 名称 [4K] 'A'.mp4")
	make(movie)
	var old: String = client.file_stamp(movie)
	check(Ops.remove(client,movie,old,false,func(): return false).get("state")=="error" and FileAccess.file_exists(movie),"No write permission")
	check(Ops.remove(client,movie,"0".repeat(56),false,allowed).get("state")=="error" and FileAccess.file_exists(movie),"Unknown file is kept")
	check(Ops.remove(client,movie,old,false,allowed).get("deleted",false) and not FileAccess.file_exists(movie),"Local file leaves its folder")
	check(DirAccess.get_files_at(folder).is_empty(),"No renamed copy remains")
	make(movie,"Replacement")
	check(Ops.remove(client,movie,old,false,allowed).get("state")=="error" and FileAccess.get_file_as_string(movie)=="Replacement","A replacement at the same path is kept")

	var held := folder.path_join("open.mp4")
	make(held)
	var stamp: String = client.file_stamp(held)
	var lock := OS.create_process("powershell.exe",["-NoProfile","-Command","$f=[IO.File]::Open('%s','Open','Read','Read');Start-Sleep 6"%held])
	OS.delay_msec(2500)
	var began := Time.get_ticks_msec()
	check(Ops.remove(client,held,stamp,false,allowed).get("state")=="error" and FileAccess.file_exists(held),"A file in use is kept")
	check(Time.get_ticks_msec()-began<3000,"No hidden Windows question")
	OS.kill(lock)

	# Larger than the bin of this drive. Windows would erase it at once.
	var huge := folder.path_join("huge.mkv")
	powershell("$f=[IO.File]::Create('%s');$f.Close();fsutil sparse setflag '%s'|Out-Null;$f=[IO.File]::OpenWrite('%s');$f.SetLength(2TB);$f.Close()"%[huge,huge,huge])
	check(FileAccess.get_size(huge)==2199023255552 and Ops.remove(client,huge,client.file_stamp(huge),false,allowed).get("state")=="error" and FileAccess.file_exists(huge),"A file larger than the bin is kept")
	DirAccess.remove_absolute(huge)

	var found := powershell("$bin=(New-Object -ComObject Shell.Application).Namespace(10);@($bin.Items()|?{$_.ExtendedProperty('System.Recycle.DeletedFrom') -eq '%s'})|%%{[IO.Path]::GetFileName($bin.GetDetailsOf($_,0));if((Get-Item -LiteralPath $_.Path -Force).Length -eq 19){Remove-Item -LiteralPath $_.Path -Force;$i=[IO.Path]::GetDirectoryName($_.Path)+'\\$I'+[IO.Path]::GetFileName($_.Path).Substring(2);Remove-Item -LiteralPath $i -Force}}"%native)
	print("PCVR_RECYCLE bin=",found.split("\n"))
	check(found.begins_with("电影 名称 [4K] 'A'") and not found.contains("Thru3D-") and found.split("\n").size()==1,"Recycle Bin shows the original name")
	for file in DirAccess.get_files_at(folder): DirAccess.remove_absolute(folder.path_join(file))
	DirAccess.remove_absolute(folder)
	print("PCVR_RECYCLE checks=",checks," failures=",failures)
	quit(mini(1,failures))
