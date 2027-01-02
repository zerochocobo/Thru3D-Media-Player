extends SceneTree
## A file server saved by its address and a name, after the router gave it another address. This PC's own file
## sharing answers for the server; no account is sent. Without a network the search is left out.
const Sources := preload("res://pcvr/sources.gd")
const GONE := "192.0.2.7" # an address kept for examples: nobody answers there
var checks := 0
var failures := 0

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_SHARE_MOVED "+label)

func share(host: String,label: String,id := "a") -> Dictionary:
	return {"id":id,"kind":"smb","provider":"smb","host":host,"name":label,"user":"","password":""}

func until(done: Callable,ms := 15000) -> bool:
	var deadline := Time.get_ticks_msec()+ms
	while not done.call() and Time.get_ticks_msec()<deadline: await process_frame
	return done.call()

## Windows keeps one account for each spelling of a server. This computer answers under two of them.
## The user does not exist here, so nothing is signed in.
func accounts() -> void:
	check(Sources.other_spellings(share(GONE,"NAS"),GONE).is_empty(),"A name that leads elsewhere is no other spelling")
	var a := share("127.0.0.1/films","localhost","h").merged({"user":"pcvr-nobody","password":"pcvr-nobody"},true)
	check("localhost" in Sources.other_spellings(a,"127.0.0.1"),"The name of the same server is")
	if Sources._connect_share("127.0.0.1","","","")!=0:
		print("PCVR_SHARE_MOVED SKIP two accounts: this computer shares nothing")
		return
	var alone := Sources._connect_share("127.0.0.1","",a.user,a.password)
	print("PCVR_SHARE_MOVED second account=",alone)
	if alone==Sources.TAKEN: check(Sources._join(a,"//127.0.0.1")!=Sources.TAKEN,"The other spelling is asked with the account")
	Sources._call_it("127.0.0.1",a.user,"localhost")
	check(Sources.place_of(a)=="localhost/films","What answered is used from then on")
	check(Sources.place_of(a.merged({"user":"another"},true))=="127.0.0.1/films","By this account only")
	Sources._call_it("127.0.0.1",a.user,"127.0.0.1")

## A share that is gone and a computer that is off: Windows has one number for both, the player two sentences.
func unreachable() -> void:
	var off := share("thru3d-no-such-pc/films","x","o")
	var told := Sources.smb(off,"",false)
	check(told.get("reason","")=="smb_no_answer" and told.get("error","")==Sources.PlaybackErrors.REASONS.smb_no_answer,"A computer that is off "+str(told))
	var why := {}
	check(Sources.resolve(off,"smb://o/film.mkv",null,why).is_empty() and why.reason=="smb_no_answer","And its film "+str(why))
	if Sources._connect_share("127.0.0.1","","","")!=0: return
	for user in ["","pcvr-nobody"]:
		var gone := share("127.0.0.1/thru3d-no-such-share","x","g").merged({"user":user,"password":user},true)
		told = Sources.smb(gone,"",false)
		if not user.is_empty():
			print("PCVR_SHARE_MOVED gone, by an unknown account ",told)
			continue
		check(told.get("reason","")=="smb_share_missing","A share that is gone "+str(told))
		why = {}
		check(Sources.resolve(gone,"smb://g/film.mkv",null,why).is_empty() and why.reason=="smb_share_missing","And its film "+str(why))

func run() -> void:
	for row in [["192.168.1.5","NAS",true],["192.168.1.5/films","NAS",true],["192.168.1.5","192.168.1.5",false],
			["192.168.1.5/films","192.168.1.5/films",false],["nas","NAS",false],["192.168.1.5"," ",false]]:
		check(Sources.follows(share(row[0],row[1]))==row[2],"Which servers are followed: "+str(row))
	check(not Sources.follows({"kind":"cloud","host":"192.168.1.5","name":"x"}),"Only shares")

	var moved := share(GONE+"/films","NAS")
	Sources._set_home(moved,{"host":"192.168.1.6/films","computer":"NAS","at":Time.get_ticks_msec()})
	check(Sources.smb_root(moved,"a/b.mkv")=="//192.168.1.6/films/a/b.mkv","A path goes where the server is")
	check(Sources.smb_root(share(GONE+"/films","NAS","b"),"b.mkv")=="//"+GONE+"/films/b.mkv","Another record stays")

	var net := preload("res://pcvr/network.gd").new()
	net.catalog = "user://moved-%d.bin"%Time.get_ticks_usec()
	root.add_child(net)
	check(net._store("a",moved.merged({"password":"kept"},true)),"Saved")
	net._shares["smb://a/films/x"] = {"kept":true}
	Sources._set_home(net._saved.a,{"host":"192.168.1.6/films","computer":"NAS","at":Time.get_ticks_msec()})
	Sources._set_home(net._saved.a.merged({"host":"192.168.1.6/films"},true),{"host":GONE+"/films","good":true})
	var epoch: int = net._epochs.get("a",0)
	var answer := {"state":"ready"}
	net._keep_home("a",true,answer)
	check(net._saved.a.host=="192.168.1.6/films" and net._saved.a.computer=="NAS" and net._saved.a.password=="kept","The new address is saved after an answer")
	check(answer.get("servers",[]).size()==1 and answer.servers[0].host=="192.168.1.6/films" and not str(answer).contains("kept"),"The menu is told")
	check(net._epochs.get("a",0)==epoch and net._shares.has("smb://a/films/x"),"What is open stays open")
	check(net._saved.a.get("was","")==GONE,"Another record of the same server may follow")
	check(Sources.home_of(net._saved.a)==net._saved.a.host,"What was found there before is forgotten")

	# A machine that only carries the name.
	var alike := share(GONE,"NAS","f")
	net._saved.f = alike
	Sources._set_home(alike,{"host":"192.168.1.7","computer":"NAS","good":true})
	net._keep_home("f",true,{"state":"ready"},false)
	check(net._saved.f.host==GONE,"A list of shares proves nothing")
	net._keep_home("f",false,{"state":"error","auth_required":true})
	check(Sources.home_of(alike)==GONE and not Sources._home(alike).get("good",false),"A server that does not know the account is left alone")
	Sources._set_home(alike,{"host":"192.168.1.7","good":true})
	check(net._store("f",share("192.168.1.8","NAS","f")) and net._store("f",alike) and Sources.home_of(alike)==GONE,"An address the user corrects is the one that is used")
	Sources._set_home(alike,{"host":"192.168.1.7","good":true})
	check(Sources.home_of(alike.merged({"name":""},true))==GONE,"Without a name nothing is followed")
	net._saved.erase("f")
	Sources.forget_home("f")
	net._saved.a = moved.duplicate()
	net._keep_home("a",false,{})
	check(net._saved.a.host==moved.host,"Nothing is saved after a failure")
	net._introduced["a"] = true

	var here := ""
	for address in IP.get_local_addresses():
		if address.is_valid_ip_address() and not address.contains(":") and (address.begins_with("192.168.") or address.begins_with("10.") or address.begins_with("172.")) \
				and Sources.knock(address): here = address
	if here.is_empty(): print("PCVR_SHARE_MOVED no network, search left out")
	else:
		var computer := OS.get_environment("COMPUTERNAME")
		var near := share(here,computer,"c")
		var from := Time.get_ticks_msec()
		Sources.settle(near,[])
		check(Sources.home_of(near)==here and Sources._home(near).get("good",false),"A server that answers is used as it is")
		print("PCVR_SHARE_MOVED answered ms=",Time.get_ticks_msec()-from)
		Sources._set_home(near,{"host":GONE,"at":-Sources.HOME_MS})
		Sources.settle(near,[])
		check(Sources.home_of(near)==here,"The saved address comes first when it answers again")
		var away := share(GONE+"/films",computer,"d")
		from = Time.get_ticks_msec()
		Sources.settle(away,[])
		var took := Time.get_ticks_msec()-from
		var found := Sources.home_of(away)
		check(found.ends_with("/films") and not found.begins_with(GONE) and Sources.knock(found.get_slice("/",0)),"Found by its name: "+str(found!=away.host))
		check(str(Sources._home(away).get("computer","")).to_lower()==computer.to_lower().left(15),"It gave its own name")
		print("PCVR_SHARE_MOVED found ms=",took)
		from = Time.get_ticks_msec()
		Sources.settle(away,[])
		check(Time.get_ticks_msec()-from<50,"Not looked for again at once")
		var other := share(GONE,"No-Such-Server-7","e")
		from = Time.get_ticks_msec()
		Sources.settle(other,[])
		check(Sources.home_of(other)==GONE,"Another machine is never taken for it")
		print("PCVR_SHARE_MOVED not found ms=",Time.get_ticks_msec()-from)
		net._saved.c = near
		net._introduced.erase("c")
		net._keep_home("c",true,{"state":"ready"})
		check(await until(func(): return str(net._saved.c.get("computer","")).to_lower()==computer.to_lower().left(15)),"Its own name is learnt")
	accounts()
	unreachable()
	net.queue_free()
	await process_frame
	print("PCVR_SHARE_MOVED checks=",checks," failures=",failures)
	quit(1 if failures else 0)
