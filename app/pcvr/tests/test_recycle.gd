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

## Another program has the file open from here on, until it is ended.
func hold(path: String) -> int:
	var told := ProjectSettings.globalize_path("user://held-%d"%Time.get_ticks_usec())
	var name := "[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('%s'))"
	var pid := OS.create_process("powershell.exe",["-NoProfile","-Command",("$f=[IO.File]::Open("+name+",'Open','Read','Read');[IO.File]::WriteAllText("+name+",'');Start-Sleep 60") \
		%[Marshalls.utf8_to_base64(path),Marshalls.utf8_to_base64(told)]])
	var until := Time.get_ticks_msec()+30000
	while Time.get_ticks_msec()<until and not FileAccess.file_exists(told): OS.delay_msec(50)
	check(FileAccess.file_exists(told),"Held by another program")
	DirAccess.remove_absolute(told)
	return pid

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

func tree(path: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.path_join("第二季/deep"))
	make(path.path_join("one.mkv"))
	make(path.path_join("notes.txt"),"kept in mind")
	make(path.path_join("第二季/two.mkv"))
	make(path.path_join("第二季/deep/three.srt"))
	DirAccess.make_dir_recursive_absolute(path.path_join(".thru3d_deleted"))
	make(path.path_join(".thru3d_deleted/old.mkv"))

func ask(client: Object,path: String,action: String,stamp: String,plan := "",allowed := func(): return true) -> Dictionary:
	return Ops.folder(client,path,{"action":action,"file":{"stamp":stamp},"plan":plan},allowed)

func folders(client: Object,base: String,allowed: Callable) -> void:
	var share := "//localhost/"+base.left(1)+"$"+base.substr(2)
	var shared := DirAccess.dir_exists_absolute(share)
	print("PCVR_RECYCLE share=",shared)
	var name := "剧集 [folder]"
	var real := base.path_join(name)
	for root in [base,share] if shared else [base]:
		var here: String = root.path_join(name)
		var side := "share: " if root==share else "disk: "
		tree(real)
		var stamp: String = client.folder_stamp(here)
		check(not stamp.is_empty(),side+"A folder can be named")
		check(ask(client,here,"delete_status",stamp).get("exists",false),side+"It is there")
		var plan := ask(client,here,"delete_prepare",stamp)
		check(plan.get("preview",false) and plan.files==5 and plan.folders==3 and plan.recycled==1,side+"What it holds is counted: %s"%[plan])
		check(ask(client,here,"delete",stamp,plan.plan,func(): return false).get("state")=="error" and DirAccess.dir_exists_absolute(real),side+"No write permission")
		check(ask(client,here,"delete",stamp,"0".repeat(64)).get("state")=="error" and FileAccess.file_exists(real.path_join("one.mkv")),side+"Nothing goes without the count that was shown")
		make(real.path_join("第二季/new.mkv"))
		check(ask(client,here,"delete",stamp,plan.plan).get("state")=="error" and FileAccess.file_exists(real.path_join("第二季/new.mkv")),side+"A file that came later saves the folder")
		plan = ask(client,here,"delete_prepare",stamp)
		check(plan.files==6,side+"Counted again")
		DirAccess.rename_absolute(real,real+" old")
		DirAccess.make_dir_absolute(real)
		check(ask(client,here,"delete",stamp,plan.plan).get("state")=="error" and DirAccess.dir_exists_absolute(real),side+"Another folder of that name is kept")
		DirAccess.remove_absolute(real)
		DirAccess.rename_absolute(real+" old",real)
		var used := real.path_join("第二季/two.mkv")
		var lock := hold(used)
		var began := Time.get_ticks_msec()
		var refused := ask(client,here,"delete",stamp,plan.plan)
		check(refused.get("state")!="ready" and FileAccess.file_exists(used),side+"A folder with a file in use: %s"%[refused])
		if root==base: check(ask(client,here,"delete_prepare",stamp).get("files",0)==6,side+"All of it is still there")
		check(Time.get_ticks_msec()-began<3000,side+"No hidden Windows question about it")
		OS.kill(lock)
		OS.delay_msec(300)
		if root!=base:
			FileAccess.set_read_only_attribute(used,true)
			check(ask(client,here,"delete_prepare",stamp).get("state")=="error" and ask(client,here,"delete",stamp,plan.plan).get("state")=="error" \
				and FileAccess.file_exists(real.path_join("one.mkv")),side+"Nothing goes when something is read-only")
			FileAccess.set_read_only_attribute(used,false)
		tree(real)
		stamp = client.folder_stamp(here)
		plan = ask(client,here,"delete_prepare",stamp)
		var link := real.path_join("link")
		OS.execute("cmd.exe",["/c","mklink","/J",link.replace("/","\\"),base.replace("/","\\")])
		check(DirAccess.dir_exists_absolute(link) and ask(client,here,"delete_prepare",stamp).get("state")=="error" and ask(client,here,"delete",stamp,plan.plan).get("state")=="error",side+"A folder with a link in it is left alone")
		check(client.folder_stamp(here.path_join("link"))=="",side+"So is a link")
		OS.execute("cmd.exe",["/c","rmdir",link.replace("/","\\")])
		check(DirAccess.dir_exists_absolute(base),side+"What the link led to is untouched")
		check(ask(client,here,"delete",stamp,plan.plan).get("deleted",false) and not DirAccess.dir_exists_absolute(real),side+"The folder goes")
		check(ask(client,here,"delete_status",stamp)=={"state":"ready","exists":false},side+"And is known to be gone")
	# Only this test's own folder, by where it came from.
	var native := base.replace("/","\\")
	var binned := powershell("$bin=(New-Object -ComObject Shell.Application).Namespace(10);@($bin.Items()|?{$_.IsFolder -and $_.ExtendedProperty('System.Recycle.DeletedFrom') -eq '%s'})|%%{[IO.Path]::GetFileName($bin.GetDetailsOf($_,0))+'|'+@(Get-ChildItem -LiteralPath $_.Path -Recurse -Force -File).Count;$i=[IO.Path]::GetDirectoryName($_.Path)+'\\$I'+[IO.Path]::GetFileName($_.Path).Substring(2);Remove-Item -LiteralPath $_.Path -Recurse -Force;Remove-Item -LiteralPath $i -Force}"%native)
	check(binned==name+"|6","The whole folder can be restored from the Recycle Bin: "+binned)
	var windows := OS.get_environment("SystemRoot").replace("\\","/")
	var home := OS.get_environment("USERPROFILE").replace("\\","/")
	for kept in [windows,windows+"/Media",OS.get_environment("ProgramFiles").replace("\\","/"),home,home.get_base_dir(),home+"/Desktop",home+"/Videos",
			home+"/AppData",home+"/AppData/Roaming",OS.get_executable_path().get_base_dir(),windows.left(3),windows.left(2),"//localhost/C$","//localhost/C$/Windows",
			base+"/../x",base+"/","relative"]:
		check(client.folder_stamp(kept)=="","Never offered: "+kept.replace(home,"~"))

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
	var lock := hold(held)
	var began := Time.get_ticks_msec()
	check(Ops.remove(client,held,stamp,false,allowed).get("state")=="error" and FileAccess.file_exists(held),"A file in use is kept")
	check(Time.get_ticks_msec()-began<3000,"No hidden Windows question")
	OS.kill(lock)

	folders(client,folder,allowed)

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
