import PhotosUI
import SwiftUI
import UIKit
import Security
import Foundation

private let orange = Color(red:0.78, green:0.225, blue:0.035)
private let cream = Color(red:1,green:0.951,blue:0.858)
private let baseTitles = ["The Grand Budapest Hotel","Past Lives","Perfect Days","Amélie","Before Sunrise","Parasite","Interstellar","The Holdovers","Tampopo","Paris, Texas","The Lunchbox"]
private let baseYears = [2014,2023,2023,2001,1995,2019,2014,2023,1985,1984,2013]
private let categories = ["Story & plot","Cinematography","Soundtrack","Acting","Impact"]
private let genres = ["Comedy","Drama","Mystery","Science Fiction","Romance","Horror","Action","Animated","Documentary","Adventure","Thriller","Fantasy"]
func clean(_ s:String)->String { s.trimmingCharacters(in:.whitespacesAndNewlines) }
func resource(_ file:String)->URL { Bundle.main.resourceURL!.appendingPathComponent("PopcornData/"+file) }
func validName(_ s:String)->Bool { s.range(of:"^[a-z0-9_]{3,24}$",options:.regularExpression) != nil }
struct Issue: LocalizedError {
    var message:String
    init(_ text:String){message=text}
    var errorDescription:String? {message}
}
struct Film:Identifiable,Hashable {
    var title:String
    var year:String = ""
    var genre:String = ""
    var cast:String = ""
    var id:String {year.isEmpty ? title : "\(title) (\(year))"}
    static func read() throws -> [Film] {
        let rows = try JSONSerialization.jsonObject(with:Data(contentsOf:resource("catalog.json"))) as? [[Any]] ?? []
        var unique=Set<String>()
        var output=[Film]()
        for r in rows.reversed() where r.count==4 {
            let f=Film(title:String(describing:r[0]),year:String(describing:r[1]),genre:String(describing:r[2]),cast:String(describing:r[3]))
            if unique.insert(f.id).inserted {output.append(f)}
        }
        // Keep the original library indices stable for accounts created in Expo.
        let tags=["Comedy · Drama","Drama · Romance","Drama","Romance · Comedy","Romance · Drama","Thriller · Drama","Science Fiction","Drama · Comedy","Comedy","Drama","Romance · Drama"]
        for i in baseTitles.indices {
            let f=Film(title:baseTitles[i],year:String(baseYears[i]),genre:tags[i])
            if unique.insert(f.id).inserted { output.append(f) }
        }
        guard !rows.isEmpty else {throw Issue("Check catalog.json in PopcornData.")}
        return output
    }
}
struct Rating:Codable {
    var score:Double=8
    var note=""
    var spoiler=false
    var categories:[Double?]=Array(repeating:nil,count:5)
}
struct Library:Codable {
    var extra:[String]=[]
    var ratings:[String:Rating]=[:]
    var saved:[Int]=[]
    var likes:[Int]=[]
    var order:[Int]?
    var name="Me"
    var titles:[String]{zip(baseTitles,baseYears).map { "\($0.0) (\($0.1))" } + extra}
    var ranked:[Int]{ratings.keys.compactMap { Int($0) }.filter { titles.indices.contains($0) }.sorted { a,b in
        let x=ratings[String(a)]?.score ?? 0, y=ratings[String(b)]?.score ?? 0
        let left=order?.firstIndex(of:a) ?? (titles.count+a)
        let right=order?.firstIndex(of:b) ?? (titles.count+b)
        return (x*10).rounded()==(y*10).rounded() ? left<right : x>y
    }}
    func index(_ f:Film)->Int? {titles.firstIndex(of:f.id)}
    mutating func add(_ f:Film)->Int {
        if let i=index(f){return i}
        extra.append(f.id)
        return titles.count-1
    }
}
struct Backup:Decodable {let library:Library; let updated_at:String}
struct Contact:Decodable,Identifiable {let handle:String;let state:String;let event:String?;let photo:String?;var id:String{handle}}
struct Post:Decodable,Identifiable {
    let id:Int;let title:String;let handle:String;let score:Double?;let note:String;let mine:Bool;let direct:Bool;let created_at:String;let breakdown:[Double]?
}
struct CircleData:Decodable {var handle:String?;var contacts:[Contact]=[];var posts:[Post]=[]}
struct Taste:Decodable {var step=2;var favorites:[String]=[]}
struct Login:Decodable {let access_token:String;let refresh_token:String;let expires_in:Double}
struct Config:Decodable {let url:String;let key:String}
enum Vault {
    static var query:[String:Any] { [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"popcorn.native",kSecAttrAccount as String:"session"] }
    static func read() throws ->String? {
        var q=query
        q[kSecReturnData as String]=true
        var item:CFTypeRef?
        let status=SecItemCopyMatching(q as CFDictionary,&item)
        if status==errSecItemNotFound{return nil}
        guard status==errSecSuccess,let data=item as? Data else {throw Issue("Unlock your device to access your session.")}
        return String(data:data,encoding:.utf8)
    }
    static func save(_ token:String) throws {
        let fields=[kSecValueData as String:Data(token.utf8)]
        var status=SecItemUpdate(query as CFDictionary,fields as CFDictionary)
        if status==errSecItemNotFound {
            var q=query
            q[kSecAttrAccessible as String]=kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            q[kSecValueData as String]=Data(token.utf8)
            status=SecItemAdd(q as CFDictionary,nil)
        }
        guard status==errSecSuccess else {throw Issue("Unable to save your session in Keychain.")}
    }
    static func clear(){SecItemDelete(query as CFDictionary)}
}

@MainActor final class Store:ObservableObject {
    enum Phase {case opening,login,friends,taste,home}
    @Published var phase=Phase.opening
    @Published var busy=false
    @Published var error:String?
    @Published var message=""
    @Published var library=Library()
    @Published var invite=""
    @Published var room:Room?
    @Published var cleared=Set<String>()
    @Published var opened=Set<String>()
    var notices:Set<String> {
        Set(circle.contacts.filter{$0.state=="received"}.compactMap{$0.event} + circle.posts.filter{$0.direct && !$0.mine}.map{String($0.id)})
    }
    var unseen:Bool {!notices.subtracting(opened).subtracting(cleared).isEmpty}
    var localKey:String {"popcorn."+(circle.handle ?? "")}
    func mark(_ ids:Set<String>,hide:Bool=false){
        opened.formUnion(ids)
        if hide {cleared.formUnion(ids)}
        UserDefaults.standard.set(Array(opened),forKey:localKey+".opened")
        UserDefaults.standard.set(Array(cleared),forKey:localKey+".hidden")
    }
    @Published var circle=CircleData()
    @Published var taste=Taste()
    @Published var movies:[Film]=[]
    @Published var suggestions:[Film]=[]
    struct Account:Decodable {var email=""; var photo:String?}
    @Published var account=Account()
    func profile(_ args:[String:Any]=[:]) async throws {
        let data=try await raw("/rest/v1/rpc/popcorn_account",args)
        account=try JSONDecoder().decode(Account.self,from:data)
    }
    @Published var tab=0
    private var lookup=[String:Film]()
    private var token=""
    private var expiry=Date.distantPast
    private var stamp:String?
    private var config:Config?
    func film(_ key:String)->Film {
        if let exact=lookup[key]{return exact}
        if let i=baseTitles.firstIndex(of:key){return lookup[library.titles[i]] ?? Film(title:key,year:String(baseYears[i]))}
        return Film(title:key)
    }
    func run(_ action:@escaping @MainActor () async throws ->Void){
        guard !busy else{return}
        busy=true
        Task {
            defer{busy=false}
            do{try await action()}catch{self.error=error.localizedDescription}
        }
    }
    func raw(_ path:String,_ body:[String:Any]?=nil,auth:Bool=true) async throws ->Data {
        if config==nil {config=try JSONDecoder().decode(Config.self,from:Data(contentsOf:resource("client.json")))}
        guard let config,let url=URL(string:config.url+path) else {throw Issue("Missing Supabase configuration.")}
        if auth && expiry.timeIntervalSinceNow<90 {try await refresh()}
        var req=URLRequest(url:url,timeoutInterval:25)
        req.setValue(config.key,forHTTPHeaderField:"apikey")
        if auth {req.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")}
        if let body {
            req.httpMethod="POST"
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody=try JSONSerialization.data(withJSONObject:body)
        }
        let (data,response)=try await URLSession.shared.data(for:req)
        let code=(response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let j=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
            if path.contains("refresh_token") && [400,401,403].contains(code){reset()}
            if path.contains("signup") && code==500 {throw Issue("Couldn’t create your account. Try a different username.")}
            throw Issue((j?["msg"] ?? j?["message"] ?? j?["error_description"]) as? String ?? "Request failed (\(code)). Please try again.")
        }
        return data
    }
    func accept(_ session:Login) throws {
        try Vault.save(session.refresh_token)
        token=session.access_token
        expiry=Date().addingTimeInterval(session.expires_in)
    }
    func refresh() async throws {
        guard let key=try Vault.read() else {reset();throw Issue("Please sign in again.")}
        let data=try await raw("/auth/v1/token?grant_type=refresh_token",["refresh_token":key],auth:false)
        try accept(JSONDecoder().decode(Login.self,from:data))
    }
    func start() async {
        do{
            guard try Vault.read() != nil else {phase = .login;return}
            try await refresh()
            try await load()
        }catch{phase = .login;message=error.localizedDescription}
    }
    func login(email:String,password:String,username:String,create:Bool) async throws {
        message=""
        let args:[String:Any]=["username":clean(username).lowercased(),"email":clean(email),"password":password,"create":create]
        let data=try await raw("/functions/v1/popcorn-entry",args,auth:false)
        try accept(JSONDecoder().decode(Login.self,from:data))
        try await load()
    }
    func reset(){
        prediction?.cancel();account=Account();Vault.clear();token="";expiry = .distantPast;stamp=nil
        room=nil;invite="";opened=[];cleared=[]
        circle=CircleData();taste=Taste();library=Library();suggestions=[];message="";tab=0;phase = .login
    }
    func signOut() async {
        _ = try? await raw("/auth/v1/logout?scope=local",[:])
        reset()
    }
    func load() async throws {
        if movies.isEmpty {
            movies=try await Task.detached {try Film.read()}.value
            lookup=Dictionary(uniqueKeysWithValues:movies.map{($0.id,$0)})
        }
        let bytes=try await raw("/rest/v1/popcorn_backups?select=library,updated_at&limit=1")
        let backup=try JSONDecoder().decode([Backup].self,from:bytes).first
        library=backup?.library ?? Library();stamp=backup?.updated_at
        try await social()
        opened=Set(UserDefaults.standard.stringArray(forKey:localKey+".opened") ?? [])
        cleared=Set(UserDefaults.standard.stringArray(forKey:localKey+".hidden") ?? [])
        try await profile()
        try await progress([:])
        if circle.handle==nil {phase = .friends}
    }
    private var reading=false
    func pollFriends() async {
        guard !busy && !reading else {return}
        if expiry.timeIntervalSinceNow<=100 {safelyRefresh();return}
        reading=true
        defer {reading=false}
        let original=token
        let snapshot=revision
        guard let data=try? await raw("/rest/v1/rpc/popcorn_social",["action":"read"]),
              !Task.isCancelled,token==original,!busy,revision==snapshot,
              let value=try? JSONDecoder().decode(CircleData.self,from:data) else{return}
        circle=value
    }
    func safelyRefresh(){run {try await self.social()}}
    private var revision=0
    func refreshFriends() async {
        guard !busy else{return}
        busy=true
        defer {busy=false}
        do { try await social() } catch {self.error=error.localizedDescription}
    }
    func social(_ action:String="read",_ params:[String:Any]=[:]) async throws {
        var p=params;p["action"]=action
        let d=try await raw("/rest/v1/rpc/popcorn_social",p)
        revision += 1
        circle=try JSONDecoder().decode(CircleData.self,from:d)
    }
    func progress(_ params:[String:Any]) async throws {
        let d=try await raw("/rest/v1/rpc/popcorn_onboarding",params)
        taste=try JSONDecoder().decode(Taste.self,from:d)
        phase=taste.step==0 ? .friends : taste.step==1 ? .taste : .home
        if phase == .home {tab=invite.isEmpty ? 0:1;recommend()}
    }
    struct PublishedRating:Decodable {let stamp:String;let circle:CircleData}
    func publish(_ next:Library,_ film:Film,_ index:Int) async throws {
        let object=try JSONSerialization.jsonObject(with:JSONEncoder().encode(next))
        let previous:Any=stamp.map{$0 as Any} ?? NSNull()
        let data=try await raw("/rest/v1/rpc/popcorn_rate",["payload":object,"previous":previous,"film":film.id,"idx":index])
        let result=try JSONDecoder().decode(PublishedRating.self,from:data)
        stamp=result.stamp
        revision += 1
        circle=result.circle
        library=next
        recommend()
    }
    func save(_ next:Library) async throws {
        let object=try JSONSerialization.jsonObject(with:JSONEncoder().encode(next))
        let previous:Any=stamp.map{$0 as Any} ?? NSNull()
        let data=try await raw("/rest/v1/rpc/popcorn_save",["payload":object,"previous":previous])
        stamp=try JSONDecoder().decode(String.self,from:data)
        library=next;recommend()
    }
    private var prediction:Task<Void,Never>?
    func recommend(){
        prediction?.cancel()
        let titles=library.titles
        var samples=taste.favorites.map{($0,1.0)}
        var seen=Set(taste.favorites)
        for i in library.ranked {
            guard let r=library.ratings[String(i)] else {continue}
            samples.append((titles[i],r.score/10))
            seen.insert(titles[i])
        }
        let input=samples, excluded=seen, catalog=movies, index=lookup
        prediction=Task {
            let results=await Task.detached(priority:.userInitiated) {
                Predictor.rank(catalog,index,input,excluded)
            }.value
            if !Task.isCancelled { suggestions=results }
        }
    }
}

@main @MainActor struct PopcornApp:App {
    @StateObject private var s=Store()
    init(){
        let top=UINavigationBarAppearance()
        top.configureWithOpaqueBackground()
        top.backgroundColor=UIColor(cream)
        top.shadowColor=UIColor(orange.opacity(0.24))
        func face(_ size:CGFloat)->UIFont {
            let base=UIFont.systemFont(ofSize:size,weight:.black)
            return UIFont(descriptor:base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor,size:size)
        }
        top.titleTextAttributes=[.foregroundColor:UIColor(ink),.font:face(19)]
        top.largeTitleTextAttributes=[.foregroundColor:UIColor(ink),.font:face(33)]
        UINavigationBar.appearance().standardAppearance=top
        UINavigationBar.appearance().scrollEdgeAppearance=top
        let bottom=UITabBarAppearance()
        bottom.configureWithOpaqueBackground()
        bottom.backgroundColor=UIColor(cream)
        bottom.shadowColor=UIColor(orange.opacity(0.44))
        bottom.stackedLayoutAppearance.normal.iconColor=UIColor(ink.opacity(0.8))
        bottom.stackedLayoutAppearance.normal.titleTextAttributes=[.foregroundColor:UIColor(ink)]
        UITabBar.appearance().standardAppearance=bottom
        UITabBar.appearance().scrollEdgeAppearance=bottom
    }
    var body:some Scene {
        WindowGroup {
            ZStack {
                Group {
                    switch s.phase {
                    case .opening: ProgressView()
                    case .login: LoginScreen()
                    case .friends: NavigationStack { Friends(setup:true) }
                    case .taste: TasteScreen()
                    case .home: MainScreen()
                    }
                }.disabled(s.busy)
                if s.busy { ProgressView().padding().background(.regularMaterial,in:Capsule()) }
            }
            .environmentObject(s).tint(orange).preferredColorScheme(.light)
            .task {await s.start()}
            .onOpenURL {url in
                guard url.scheme=="popcornmovies",url.host=="night",let id=UUID(uuidString:url.lastPathComponent) else{return}
                s.invite=id.uuidString.lowercased()
                s.tab=1
            }
            .alert("Popcorn",isPresented:Binding(get:{s.error != nil},set:{if !$0{s.error=nil}})){
                Button("OK"){s.error=nil}
            } message:{Text(s.error ?? "")}
        }
    }
}
struct Brand:View {
    var body:some View {
        HStack(spacing:4){
            if let icon=UIImage(contentsOfFile:resource("icon.png").path){
                Image(uiImage:icon).resizable().frame(width:34,height:34).clipShape(RoundedRectangle(cornerRadius:9))
            }
            Text("popcorn").font(.system(size:26,weight:.black,design:.serif)).italic().foregroundStyle(orange)
        }
    }
}
struct LoginScreen:View {
    @EnvironmentObject var s:Store
    @State private var create=false
    @State private var email=""
    @State private var username=""
    @State private var password=""
    var body:some View {
        ScrollView {
            VStack(spacing:18) {
                Marquee().padding(.top,24)
                Brand().scaleEffect(1.48).padding(.vertical,30)
                Marquee()
                Text(create ? "Create your account":"Log in").font(.system(.largeTitle,design:.serif,weight:.black))
                if create {TextField("Email",text:$email).keyboardType(.emailAddress).textContentType(.emailAddress)}
                TextField("Username",text:$username).textContentType(.username)
                if create {
                    Text("Username • 3–24 letters, numbers or underscores").font(.caption)
                    Text("Password • 10+ characters with a letter and a number").font(.caption)
                }
                SecureField("Password",text:$password).textContentType(create ? .newPassword : .password)
                if !s.message.isEmpty {Text(s.message).font(.callout)}
                Button {
                    s.run {
                        try await s.login(email:email,password:password,username:username,create:create)
                        create=false
                        password=""
                    }
                } label:{Text(create ? "Create account":"Log in").frame(maxWidth:.infinity)}
                .buttonStyle(.borderedProminent)
                .disabled(!validName(clean(username).lowercased()) || password.isEmpty || (create && (!email.contains("@") || password.count<10 || password.range(of:"[A-Za-z]",options:.regularExpression)==nil || password.range(of:"[0-9]",options:.regularExpression)==nil)))
                Button(create ? "Already a member? Log in":"New here? Create an account"){
                    create.toggle();password="";s.message=""
                }.font(.callout.bold())
            }.textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder).controlSize(.large).padding(28)
        }.background(CinemaPaper())
    }
}
struct Friends:View {
    @EnvironmentObject var s:Store
    var setup=false
    @State private var name=""
    var target:String {clean(name).lowercased().trimmingCharacters(in:CharacterSet(charactersIn:"@"))}
    var body:some View {
        List {
            Marquee().listRowBackground(Color.clear)
            Section(s.circle.handle == nil ? "Choose your username":"Find a friend by username"){
                TextField("@username",text:$name).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(s.circle.handle == nil ? "Save username":"Send friend request"){
                    s.run {
                        try await s.social(s.circle.handle == nil ? "register":"request",["handle":target])
                        name=""
                    }
                }.disabled(!validName(target))
            }
            if setup && s.circle.handle != nil {
                Section("Optional • You can add friends anytime"){
                    Button("Continue"){advance()}.buttonStyle(.borderedProminent)
                    Button("Skip for now"){advance()}
                }
            }
            let incoming=s.circle.contacts.filter{$0.state=="received"}
            let accepted=s.circle.contacts.filter{$0.state=="friend"}.sorted{$0.handle<$1.handle}
            let outgoing=s.circle.contacts.filter{$0.state=="sent"}
            if !incoming.isEmpty {
                Section("Requests received"){
                    ForEach(incoming){c in
                        HStack {
                            Text("@"+c.handle)
                            Spacer()
                            Button("Accept"){act("accept",c)}
                            Button("Decline",role:.destructive){act("remove",c)}
                        }.buttonStyle(.borderless)
                    }
                }
            }
            Section("My friends (\(accepted.count))"){
                if accepted.isEmpty {Text("Send a request above to start your list.").foregroundStyle(.secondary)}
                ForEach(accepted){c in
                    NavigationLink("@"+c.handle){FriendPage(handle:c.handle)}
                        .swipeActions(allowsFullSwipe:false){
                            Button("Remove",role:.destructive){act("remove",c)}
                        }
                }
            }
            if !outgoing.isEmpty {
                Section("Sent requests"){
                    ForEach(outgoing){c in
                        HStack {
                            Text("@"+c.handle)
                            Spacer()
                            Button("Cancel"){act("remove",c)}
                        }.buttonStyle(.borderless)
                    }
                }
            }
        }.paper().navigationTitle(setup ? "Add friends":"Friends")
        .refreshable {await s.refreshFriends()}
        .toolbar{if setup {Button("Log out"){s.run{await s.signOut()}}}}
    }
    func act(_ action:String,_ c:Contact){s.run{try await s.social(action,["handle":c.handle])}}
    func advance(){s.run{try await s.progress(["step_value":1])}}
}
extension View {
    func paper()->some View {scrollContentBackground(.hidden).background(CinemaPaper()).listSectionSpacing(14).listRowSpacing(3).fontDesign(.serif)}
}
struct TasteScreen:View {
    @EnvironmentObject var s:Store
    @State private var deck=[String]()
    @State private var chosen=[String]()
    @State private var offset:CGFloat=0
    func vote(_ yes:Bool){
        guard let card=deck.first else{return}
        if yes {chosen.append(card)}
        offset=0
        deck.removeFirst()
    }
    func finish(_ choices:[String]){
        s.run {try await s.progress(["step_value":2,"choices":choices])}
    }
    var body:some View {
        VStack(spacing:20){
            Brand()
            ReelHeading("What do you love?")
            Text("Recommended • Swipe right to favorite, left to pass.").font(.callout).multilineTextAlignment(.center)
            if let card=deck.first {
                VStack(spacing:20){
                    if genres.contains(card){Image(systemName:"theatermasks").font(.largeTitle)} else {Poster(f:s.film(card),width:103)}
                    Text(s.taste.favorites.contains(card) ? "LOVED BEFORE" : (genres.contains(card) ? "GENRE":"MOVIE")).tracking(4)
                    Text(card).font(.system(.largeTitle,design:.serif,weight:.bold)).multilineTextAlignment(.center)
                    Text("\(deck.count) left").font(.caption)
                }.padding().frame(maxWidth:.infinity,maxHeight:.infinity)
                .foregroundStyle(cream).background(offset > 40 ? Color.teal : orange,in:RoundedRectangle(cornerRadius:26))
                .rotationEffect(.degrees(Double(offset)/18)).offset(x:offset)
                .gesture(DragGesture().onChanged{offset=$0.translation.width}.onEnded{v in
                    if abs(v.translation.width)>65 {vote(v.translation.width>0)} else {offset=0}
                })
                HStack(spacing:34){
                    Button("Pass",systemImage:"xmark"){vote(false)}
                    Button("Love",systemImage:"heart.fill"){vote(true)}
                }.buttonStyle(.bordered)
            } else {Spacer();Text("Ready for your first screening?");Spacer()}
            Button("Continue • \(chosen.count) favorites"){finish(chosen)}.buttonStyle(.borderedProminent)
            Button("Skip without saving"){finish(s.taste.favorites)}
        }.padding(24).background(CinemaPaper())
        .onAppear {
            deck=zip(genres,Library().titles).flatMap{[$0.0,$0.1]} + ["Fantasy"]
            deck += s.taste.favorites.filter{!deck.contains($0)}
        }
    }
}

struct MainScreen:View {
    @EnvironmentObject var s:Store
    var body:some View {
        NavigationStack {
            TabView(selection:$s.tab){
                Home().tabItem{Label("Home",systemImage:"house.fill")}.tag(0)
                NightScreen().tabItem{Label("Movie Night",systemImage:"moon.stars")}.tag(1)
                Search(rate:true).tabItem{Label("Rate",systemImage:"plus.circle.fill")}.tag(2)
                Watch().tabItem{Label("Watchlist",systemImage:"bookmark")}.tag(3)
                Rankings().tabItem{Label("Rankings",systemImage:"trophy")}.tag(4)
            }.navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarLeading){NavigationLink{Search()} label:{Label("Search",systemImage:"magnifyingglass")}}
                ToolbarItem(placement:.principal){Brand()}
                ToolbarItemGroup(placement:.topBarTrailing){
                    NavigationLink{Inbox()} label:{
                        Image(systemName:"bell").overlay(alignment:.topTrailing){
                            if s.unseen {Circle().fill(orange).frame(width:10,height:10).offset(x:3,y:-2)}
                        }.accessibilityLabel(s.unseen ? "New notifications":"Notifications")
                    }
                    NavigationLink{Personal()} label:{Label("Profile",systemImage:"person.crop.circle")}
                }
            }
        }.id(s.invite).task {
            while !Task.isCancelled {
                await s.pollFriends()
                do {try await Task.sleep(for:.seconds(20))} catch {return}
            }
        }
    }
}
private let ink=Color(red:0.19,green:0.105,blue:0.08)
private let stock=Color(red:1,green:0.98,blue:0.93)
private let gold=Color(red:0.95,green:0.62,blue:0.19)

struct Marquee:View {
    var body:some View {
        VStack(spacing:2){
            orange.frame(height:3)
            gold.frame(height:2)
            orange.frame(height:1)
        }.accessibilityHidden(true)
    }
}
struct CinemaPaper:View {
    var body:some View {
        cream.overlay {
            Canvas { context,size in
                var flecks=Path()
                var seed:UInt64=41
                func sample()->CGFloat {
                    seed=seed &* 1664525 &+ 1013904223
                    return CGFloat(seed & 65535)/65535
                }
                for _ in 0..<Int(size.width*size.height/48){
                    flecks.addRect(CGRect(x:sample()*size.width,y:sample()*size.height,width:1.2,height:0.75))
                }
                context.fill(flecks,with:.color(ink.opacity(0.07)))
            }
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}
struct ReelHeading:View {
    let title:String
    init(_ title:String){self.title=title}
    var body:some View {
        HStack(spacing:10){
            Marquee()
            Text(title).font(.system(.title2,design:.serif,weight:.black)).italic().fixedSize(horizontal:true,vertical:false)
            Marquee()
        }.foregroundStyle(ink).padding(.vertical,5).listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}
struct Home:View {
    @EnvironmentObject var s:Store
    @State private var page=0
    var posts:[Post]{s.circle.posts.filter{!$0.mine && !$0.direct}}
    var body:some View {
        VStack(spacing:0){
            HStack(spacing:18){
                ForEach(0..<2,id:\.self){i in
                    Button {
                        page=i
                    } label:{
                        Text(i==0 ? "Friends":"For You")
                            .font(.system(.title3,design:.serif,weight:.black))
                            .foregroundStyle(i==page ? orange:ink)
                            .padding(.vertical,9).frame(maxWidth:.infinity)
                            .overlay(alignment:.bottom){if page==i {Marquee()}}
                    }.accessibilityAddTraits(i==page ? .isSelected:[])
                }
            }.padding(.horizontal,22)
            if page==0 {
                NavigationLink {Friends()} label:{
                    HStack{
                        Label("My friends & requests",systemImage:"person.2.fill")
                        Spacer()
                        let pending=s.circle.contacts.filter{$0.state=="received"}.count
                        if pending>0 {Text("\(pending)").foregroundStyle(stock).padding(5).background(orange,in:Circle())}
                        Image(systemName:"chevron.right")
                    }.font(.subheadline.bold()).padding(.horizontal,22).frame(minHeight:44)
                }
                let feed=posts
                ScrollView(.vertical){
                    LazyVStack(spacing:0){
                        if feed.isEmpty {
                            ContentUnavailableView("No ratings yet",systemImage:"film.stack",description:Text("When friends rate a movie, it’ll appear here. Explore For You in the meantime."))
                                .containerRelativeFrame(.vertical)
                        }
                        ForEach(feed){post in
                            FeatureReview(post:post,number:(feed.firstIndex{$0.id==post.id} ?? 0)+1,total:feed.count)
                                .containerRelativeFrame(.vertical,count:2,span:1,spacing:0)
                        }
                    }.scrollTargetLayout()
                }.scrollIndicators(.hidden).scrollTargetBehavior(.paging)
                .refreshable {await s.run{try await s.load()}}
            } else {
                List {
                    if let pick=s.suggestions.first {
                        Button("Update my movie taste",systemImage:"slider.horizontal.3"){s.phase = .taste}
                        ReelHeading("Your weekly pick")
                        NavigationLink{Detail(f:pick)} label:{
                            VStack(spacing:10){
                                Poster(f:pick,width:178)
                                Text(pick.title).font(.system(.title,design:.serif,weight:.black))
                                Text(pick.year+" • "+pick.genre).font(.subheadline)
                            }.frame(maxWidth:.infinity).multilineTextAlignment(.center).foregroundStyle(cream).padding(.vertical,14)
                        }.listRowBackground(ink)
                        ReelHeading("Explore more")
                        ForEach(s.suggestions.dropFirst()){MovieLink(f:$0)}
                    } else {ProgressView()}
                }.paper().refreshable{await s.run{try await s.load()}}
            }
        }.background(CinemaPaper())
    }
}
struct FeatureReview:View {
    @EnvironmentObject var s:Store
    @Environment(\.dynamicTypeSize) var typeSize
    let post:Post
    let number:Int
    let total:Int
    @State private var reading=false
    var film:Film {s.film(post.title)}
    var spoiler:Bool {post.note.lowercased().hasPrefix("spoiler") || post.note.hasPrefix("[Spoiler")}
    var body:some View {
        GeometryReader { proxy in
            let height=proxy.size.height
            let width=min(proxy.size.width*0.36,max(40,(height-38)/1.5))
            HStack(spacing:14){
                NavigationLink {Detail(f:film)} label:{Poster(f:film,width:width)}
                    .buttonStyle(.plain)
                VStack(alignment:.leading,spacing:5){
                    HStack(spacing:4){
                        NavigationLink {FriendPage(handle:post.handle)} label:{
                            HStack(spacing:5){
                                Avatar(handle:post.handle).scaleEffect(0.79).frame(width:31,height:31)
                                Text("@"+post.handle).font(.subheadline.bold()).lineLimit(1)
                            }
                        }.buttonStyle(.plain)
                        Spacer(minLength:0)
                        Bookmark(f:film).labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                    if height>205 {Marquee()}
                    NavigationLink {Detail(f:film)} label:{
                        Text(film.title).font(.system(size:22,weight:.black,design:.serif))
                            .lineLimit(height>210 ? 2:1).minimumScaleFactor(0.7)
                            .multilineTextAlignment(.leading)
                    }.buttonStyle(.plain)
                    if let score=post.score {
                        Text("🍿 \(score,specifier:"%.1f") / 10").font(.system(.headline,design:.serif,weight:.black)).foregroundStyle(orange)
                    }
                    if !post.note.isEmpty && height>230 && typeSize <= .xLarge {
                        Button{reading=true} label:{
                            Text(spoiler ? "Reveal spoiler":post.note).font(.subheadline).italic()
                                .multilineTextAlignment(.leading).lineLimit(height>270 ? 2:1)
                        }.buttonStyle(.plain)
                    }
                    HStack{
                        Button("Full review"){reading=true}.font(.footnote.bold()).foregroundStyle(orange)
                        Spacer()
                        Text("\(number) / \(total)").font(.caption2.monospacedDigit())
                    }.padding(.vertical,4)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.dynamicTypeSize(...DynamicTypeSize.large)
            .padding(.horizontal,12)
            .frame(width:max(0,proxy.size.width-28),height:max(0,height-12))
            .foregroundStyle(ink).background(stock,in:RoundedRectangle(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).stroke(orange.opacity(0.28)))
            .shadow(color:ink.opacity(0.1),radius:3,y:2)
            .padding(.horizontal,14).padding(.vertical,6)
        }
        .sheet(isPresented:$reading){
            NavigationStack {
                ScrollView {
                    VStack(spacing:16){
                        Poster(f:film,width:190)
                        Text(post.title).font(.system(.title,design:.serif,weight:.black)).multilineTextAlignment(.center)
                        if let score=post.score {Text("🍿 \(score,specifier:"%.1f") / 10").font(.title2.bold()).foregroundStyle(orange)}
                        if let values=post.breakdown {RatingBars(values:values)}
                        Marquee()
                        Note(text:post.note)
                        Text(String(post.created_at.prefix(10))).font(.caption.monospaced())
                    }.padding(22)
                }.background(CinemaPaper()).navigationTitle("@"+post.handle).navigationBarTitleDisplayMode(.inline)
                .toolbar{Button("Done"){reading=false}}
            }.presentationDragIndicator(.visible)
        }
    }
}
struct MovieLink:View {
    var f:Film
    var rate=false
    var body:some View {
        NavigationLink {
            if rate {Editor(f:f)} else {Detail(f:f)}
        } label:{
            HStack(spacing:14){Poster(f:f)
VStack(alignment:.leading,spacing:5){
                Text(f.title).font(.system(.headline,design:.serif))
                Text([f.year,f.genre].filter{!$0.isEmpty}.joined(separator:" • ")).font(.caption).foregroundStyle(.secondary)
            }.padding(.vertical,4)}
        }
    }
}
struct Search:View {
    @EnvironmentObject var s:Store
    var rate=false
    @State private var text=""
    var body:some View {
        List {
            ReelHeading(rate ? "Rate a movie":"Movie search")
            Section {
                TextField("Search by title",text:$text).autocorrectionDisabled()
                if clean(text).isEmpty {
                    ForEach(s.suggestions){MovieLink(f:$0,rate:rate)}
                } else {
                    ForEach(Array(s.movies.lazy.filter{$0.title.localizedStandardContains(clean(text))}.prefix(60))){MovieLink(f:$0,rate:rate)}
                }
            }
            if !clean(text).isEmpty && text.count<=160 {
                Section("Missing a title? Add manually"){ MovieLink(f:Film(title:clean(text)),rate:rate) }
            }
        }.paper()
    }
}
struct PostRow:View {
    @EnvironmentObject var s:Store
    var post:Post
    var body:some View {
        NavigationLink {Detail(f:s.film(post.title))} label:{
            HStack(spacing:14){Poster(f:s.film(post.title))
            VStack(alignment:.leading,spacing:7){
                Text(post.title).font(.headline)
                if let score=post.score {Text("🍿 \(score,specifier:"%.1f") / 10").bold()}
                if let values=post.breakdown {RatingBars(values:values)}
                Note(text:post.note)
                Text(String(post.created_at.prefix(10))).font(.caption).foregroundStyle(.secondary)
            }}
        }
    }
}
struct RatingBars:View {
    let values:[Double]
    var body:some View {
        VStack(spacing:3){
            ForEach(0..<min(values.count,categories.count),id:\.self){i in
                HStack(spacing:4){
                    Text(categories[i]).frame(width:84,alignment:.leading).lineLimit(1).minimumScaleFactor(0.7)
                    ProgressView(value:values[i],total:10).tint(orange)
                    Text(String(format:"%.1f",values[i])).monospacedDigit()
                }
            }
        }.font(.caption2)
    }
}
struct Note:View {
    var text:String
    var spoiler=false
    var body:some View {
        if spoiler || text.lowercased().hasPrefix("spoiler") || text.hasPrefix("[Spoiler") {
            DisclosureGroup("Reveal spoiler"){Text(text)}
        } else if !text.isEmpty {Text(text)}
    }
}
struct FriendPage:View {
    @EnvironmentObject var s:Store
    var handle:String
    @State private var top=[Post]()
    @State private var loading=true
    var body:some View {
        List {
            ReelHeading("Top five")
            Section {
                if loading {ProgressView()} else if top.isEmpty {Text("No shared ratings yet.")}
                ForEach(top){PostRow(post:$0)}
            }
        }.navigationTitle("@"+handle).paper().task {
            do {
                let data=try await s.raw("/rest/v1/rpc/popcorn_top",["friend_name":handle])
                top=try JSONDecoder().decode([Post].self,from:data)
            } catch {s.error=error.localizedDescription}
            loading=false
        }
    }
}
struct Inbox:View {
    @EnvironmentObject var s:Store
    var body:some View {
        List {
            ReelHeading("Friend requests")
            Section {
                let requests=s.circle.contacts.filter{$0.state=="received" && !s.cleared.contains($0.event ?? "")}
                if requests.isEmpty {Text("No new requests.").foregroundStyle(.secondary)}
                ForEach(requests){c in
                    VStack(alignment:.leading,spacing:10){
                        Text("@"+c.handle).bold()
                        HStack {
                            Button("Accept"){s.run{try await s.social("accept",["handle":c.handle])}}.buttonStyle(.borderedProminent)
                            Button("Decline"){s.run{try await s.social("remove",["handle":c.handle])}}.buttonStyle(.bordered)
                            Spacer()
                            Button("Clear"){s.mark([c.event ?? ""],hide:true)}.buttonStyle(.borderless)
                        }
                    }
                }
            }
            ReelHeading("Recommendations")
            Section {
                let posts=s.circle.posts.filter{$0.direct && !$0.mine && !s.cleared.contains(String($0.id))}
                if posts.isEmpty {Text("No recommendations yet.").foregroundStyle(.secondary)}
                ForEach(posts){p in
                    VStack(alignment:.leading,spacing:10){
                        HStack{Avatar(handle:p.handle);Text("@"+p.handle).bold();Spacer()
                            Button("Clear"){s.mark([String(p.id)],hide:true)}.buttonStyle(.borderless)}
                        PostRow(post:p)
                        Bookmark(f:s.film(p.title)).buttonStyle(.bordered)
                    }
                }
            }
        }.navigationTitle("Notifications").paper()
        .toolbar {Button("Clear all"){s.mark(s.notices,hide:true)}.disabled(s.notices.isSubset(of:s.cleared))}
        .task {s.mark(s.notices);await s.pollFriends()}
        .onChange(of:s.notices){_,ids in s.mark(ids)}
        .refreshable{await s.refreshFriends()}
    }
}
struct Bookmark:View {
    @EnvironmentObject var s:Store
    var f:Film
    var saved:Bool {s.library.index(f).map{s.library.saved.contains($0)} ?? false}
    var body:some View {
        Button(saved ? "Remove from watchlist":"Add to watchlist",systemImage:saved ? "bookmark.fill":"bookmark"){
            s.run {
                var next=s.library
                let i=next.add(f)
                if saved {next.saved.removeAll{$0==i}} else {next.saved.append(i)}
                try await s.save(next)
            }
        }
    }
}
struct Detail:View {
    @EnvironmentObject var s:Store
    var f:Film
    @State private var rec=""
    @State private var enlarged=false
    var body:some View {
        List {
            Section {
                VStack(spacing:12){
                    Button {enlarged=true} label:{
                        Poster(f:f,width:196).overlay(alignment:.bottomTrailing){
                            Image(systemName:"arrow.up.left.and.arrow.down.right").font(.caption.bold())
                                .padding(9).foregroundStyle(stock).background(ink.opacity(0.85),in:Circle()).padding(7)
                        }
                    }.buttonStyle(.plain).accessibilityLabel("Enlarge poster")
                    Text(f.id).font(.system(.title,design:.serif,weight:.black)).multilineTextAlignment(.center)
                    Marquee()
                }.frame(maxWidth:.infinity).padding(.vertical,8).listRowBackground(stock)
                if !f.genre.isEmpty {Text(f.genre)}
                if !f.cast.isEmpty {Text(f.cast).font(.callout)}
                Bookmark(f:f)
                NavigationLink("Rate or edit"){Editor(f:f)}
            }
            if let index=s.library.index(f),let r=s.library.ratings[String(index)] {
                Section("Your rating"){
                    Text("🍿 \(r.score,specifier:"%.1f") / 10")
                    Note(text:r.note,spoiler:r.spoiler)
                    if let post=s.circle.posts.first(where:{$0.mine && !$0.direct && s.film($0.title).id==f.id}){
                        Button("Unshare rating"){s.run{try await s.social("delete",["post_id":post.id])}}
                        Text("Saving edits will update this rating for your friends.").font(.caption)
                    }
                }
            }
            let posts=s.circle.posts.filter{!$0.direct && !$0.mine && s.film($0.title).id==f.id}
            if !posts.isEmpty {
                Section("Friends"){
                    let avg=posts.compactMap{$0.score}.reduce(0,+)/Double(posts.count)
                    Text("Average 🍿 \(avg,specifier:"%.1f")")
                    ForEach(posts){p in
                        VStack(alignment:.leading){
                            Text("@\(p.handle) • \(p.score ?? 0,specifier:"%.1f")").bold()
                            if let values=p.breakdown {RatingBars(values:values)}
                            Note(text:p.note)
                        }
                    }
                }
            }
            let friends=s.circle.contacts.filter{$0.state=="friend"}
            if !friends.isEmpty {
                Section("Recommend privately"){
                    TextField("Add a message",text:$rec)
                    Menu("Send to…"){
                        ForEach(friends){c in
                            Button("@"+c.handle){
                                s.run{
                                    try await s.social("recommend",["film":f.id,"handle":c.handle,"comment_text":rec])
                                    rec=""
                                    s.error="Sent to @"+c.handle
                                }
                            }
                        }
                    }
                }
            }
        }.paper()
        .fullScreenCover(isPresented:$enlarged){
            GeometryReader { proxy in
                ZStack(alignment:.topTrailing){
                    ink.ignoresSafeArea()
                    Poster(f:f,width:max(1,min(proxy.size.width-16,(proxy.size.height-16)/1.5)))
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                    Button {enlarged=false} label:{
                        Image(systemName:"xmark").font(.headline).padding(14)
                            .foregroundStyle(ink).background(cream,in:Circle())
                    }.padding(8).accessibilityLabel("Close poster")
                }
            }
        }
    }
}

struct Editor:View {
    @EnvironmentObject var s:Store
    @Environment(\.dismiss) var dismiss
    var f:Film
    @State private var r=Rating()
    @State private var ties=[Int]()
    @State private var low=0
    @State private var high=0
    @State private var comparing=false
    func prepare(){
        let lib=s.library
        r.score=(r.score*10).rounded()/10
        ties=lib.ranked.filter{i in
            guard i != lib.index(f),let value=lib.ratings[String(i)] else{return false}
            return (value.score*10).rounded()==(r.score*10).rounded()
        }
        low=0;high=ties.count
        if ties.isEmpty {commit()} else {comparing=true}
    }
    func commit(){
        comparing=false
        s.run {
            var next=s.library
            let i=next.add(f)
            var group=ties
            group.insert(i,at:low)
            next.order=next.ranked.filter{!group.contains($0)}+group
            r.note=clean(r.note)
            if r.note.isEmpty {r.spoiler=false}
            next.ratings[String(i)]=r
            next.saved.removeAll{$0==i}
            try await s.publish(next,f,i)
            dismiss()
        }
    }
    func choose(_ first:Bool){
        let mid=(low+high)/2
        if first {high=mid} else {low=mid+1}
        if low==high {commit()}
    }
    var body:some View {
        Form {
            Section(f.id){
                Poster(f:f,width:90)
                Text("Rate all five categories • \(r.categories.compactMap{$0}.count)/5").font(.subheadline)
                ForEach(categories.indices,id:\.self){i in
                    VStack {
                        HStack {
                            Text(categories[i])
                            Spacer()
                            Text(r.categories[i].map{String(format:"%.1f",$0)} ?? "—")
                        }
                        Slider(value:Binding(get:{r.categories[i] ?? 5},set:{r.categories[i]=$0}),in:0...10,step:0.1,onEditingChanged:{ active in
                            if active && r.categories[i]==nil {r.categories[i]=5}
                        }).accessibilityLabel(categories[i])
                    }
                }
            }
            Section("Overall rating"){
                Text("🍿 \(r.score,specifier:"%.1f") / 10").font(.title.bold())
                Slider(value:$r.score,in:0...10,step:0.1)
            }
            Section("Review • optional"){
                TextField("What did you think?",text:$r.note,axis:.vertical).lineLimit(2...9)
                if !clean(r.note).isEmpty {Toggle("Contains spoilers",isOn:$r.spoiler)}
            }
            Text("Your friends will see your rating, category scores and any review you include.").font(.footnote)
            Button{prepare()} label:{Text("Save & share with friends").bold().frame(maxWidth:.infinity)}.buttonStyle(.borderedProminent).controlSize(.large).disabled(r.categories.contains(nil) || r.note.utf16.count>2990)
            if r.note.utf16.count>2990 {Text("Shorten your note to 2,990 characters.")}
        }.paper().navigationTitle("Rate movie")
        .sheet(isPresented:$comparing){
            VStack(spacing:22){
                Text("Which would you rank higher?").font(.title2.bold()).multilineTextAlignment(.center)
                if low<high {
                    let other=s.film(s.library.titles[ties[(low+high)/2]])
                    HStack(alignment:.top){
                        Button{choose(true)} label:{VStack{Poster(f:f,width:125);Text(f.id)}}
                        Button{choose(false)} label:{VStack{Poster(f:other,width:125);Text(other.id)}}
                    }.buttonStyle(.plain)
                }
                Button("Cancel"){comparing=false}
            }.padding().presentationBackground(cream)
        }.onAppear {
            if let i=s.library.index(f),let old=s.library.ratings[String(i)] {
                r=old
                if r.categories.count != 5 {r.categories=Rating().categories}
            }
        }
    }
}
struct Rankings:View {
    @EnvironmentObject var s:Store
    var body:some View {
        List {
            ReelHeading("My rankings")
            Section {
                let ids=s.library.ranked
                if ids.isEmpty {Text("Tap + to rate your first movie.")}
                ForEach(0..<ids.count,id:\.self){position in
                    let i=ids[position]
                    if let r=s.library.ratings[String(i)] {
                        NavigationLink{Detail(f:s.film(s.library.titles[i]))} label:{
                            HStack(spacing:14){Poster(f:s.film(s.library.titles[i]))
VStack(alignment:.leading,spacing:7){
                                Text("#\(position+1)  \(s.library.titles[i])").font(.headline)
                                Text("🍿 \(r.score,specifier:"%.1f")").font(.system(.title3,design:.serif,weight:.black)).foregroundStyle(orange)
                                Note(text:r.note,spoiler:r.spoiler)
                            }.padding(.vertical,6)}
                        }
                    }
                }
            }
        }.paper()
    }
}
struct Watch:View {
    @EnvironmentObject var s:Store
    @State private var pick:Film?
    var films:[Film] {s.library.saved.compactMap{i in
        guard s.library.titles.indices.contains(i) else{return nil}
        return s.film(s.library.titles[i])
    }}
    var body:some View {
        List {
            ReelHeading("Watchlist")
            Section {
                if films.isEmpty {
                    Text("Search for a movie and add it to your watchlist to get started.")
                    NavigationLink("Find movies"){Search()}
                } else {
                    Button{pick=films.randomElement()} label:{
                        Label("Pick for me",systemImage:"shuffle").bold().frame(maxWidth:.infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                }
                if let pick, films.contains(pick) {MovieLink(f:pick)}
            }
            ForEach(films){MovieLink(f:$0)}
        }.paper()
    }
}

struct Personal:View {
    @EnvironmentObject var s:Store
    @State private var selected:PhotosPickerItem?
    var body:some View {
        List {
            Section {
                VStack(spacing:16){
                    if let encoded=s.account.photo,let data=Data(base64Encoded:encoded),let image=UIImage(data:data){
                        Image(uiImage:image).resizable().scaledToFill().frame(width:112,height:112).clipShape(Circle())
                    } else {
                        Image(systemName:"person.crop.circle").font(.system(size:90)).foregroundStyle(orange)
                    }
                    PhotosPicker(selection:$selected,matching:.images){
                        Text(s.account.photo == nil ? "Add photo":"Change photo")
                    }.buttonStyle(.borderless)
                }.frame(maxWidth:.infinity).padding(.vertical)
                if s.account.photo != nil {
                    Button("Remove photo",role:.destructive){s.run{try await s.profile(["image_value":""])}}
                }
            }
            ReelHeading("Account")
            Section {
                LabeledContent("Username",value:"@"+(s.circle.handle ?? ""))
                LabeledContent("Email",value:s.account.email)
            }
            Button("Log out",role:.destructive){s.run{await s.signOut()}}
        }.paper().navigationTitle("My profile")
        .onChange(of:selected){_,item in
            guard let item else{return}
            s.run {
                defer {selected=nil}
                guard let data=try await item.loadTransferable(type:Data.self),
                      let image=UIImage(data:data) else {throw Issue("Choose another photo.")}
                let format=UIGraphicsImageRendererFormat()
                format.scale=1
                let side:CGFloat=256
                let factor=side/min(image.size.width,image.size.height)
                let w=image.size.width*factor,h=image.size.height*factor
                let jpeg=UIGraphicsImageRenderer(size:CGSize(width:side,height:side),format:format)
                    .jpegData(withCompressionQuality:0.76){_ in
                        image.draw(in:CGRect(x:(side-w)/2,y:(side-h)/2,width:w,height:h))
                    }
                try await s.profile(["image_value":jpeg.base64EncodedString()])
            }
        }
    }
}

// Regularized logistic regression trained locally on explicit preferences.
enum Predictor {
    static func features(_ f:Film)->[(String,Double)] {
        var x=[(String,Double)]()
        if !f.genre.isEmpty {
            let tags=f.genre.components(separatedBy:" · ")
            for g in tags {x.append((g,1/sqrt(Double(tags.count))))}
        }
        if let y=Int(f.year){x.append(("decade\(y/10)",0.35))}
        if !f.cast.isEmpty {
            for name in f.cast.components(separatedBy:", ").prefix(5){x.append((name,0.45))}
        }
        return x
    }
    static func rank(_ movies:[Film],_ index:[String:Film],_ samples:[(String,Double)],_ seen:Set<String>)->[Film] {
        var weights=[String:Double]()
        func score(_ x:[(String,Double)])->Double {
            x.reduce(0.0){$0+(weights[$1.0] ?? 0)*$1.1}
        }
        let training=samples.map{(key,value) -> ([(String,Double)],Double) in
            if let f=index[key]{return (features(f),value)}
            return ([(key,1.0)],value)
        }
        for _ in 0..<12 {
            for (x,target) in training {
                let error=target-1/(1+exp(-score(x)))
                for (key,value) in x {
                    let old=weights[key] ?? 0
                    weights[key]=old*0.996+0.35*error*value
                }
            }
        }
        let week=Int(Date().timeIntervalSince1970/604800)
        var ranked=[(Film,Double)]()
        for (i,f) in movies.enumerated() where !f.genre.isEmpty && !f.cast.isEmpty && !seen.contains(f.id) {
            let variety=Double(((i+week*137)*48271)%65537)/65537
            ranked.append((f,score(features(f))+0.17*variety))
        }
        ranked.sort{$0.1>$1.1}
        guard !ranked.isEmpty else{return []}
        let weekly=ranked.remove(at:week%min(12,ranked.count)).0
        return [weekly]+ranked.prefix(14).map{$0.0}
    }
}

struct Avatar:View {
    @EnvironmentObject var s:Store
    let handle:String
    var body:some View {
        Group {
            if let raw=s.circle.contacts.first(where:{$0.handle==handle})?.photo,
               let bytes=Data(base64Encoded:raw),let image=UIImage(data:bytes){
                Image(uiImage:image).resizable().scaledToFill()
            } else {
                Text(String(handle.prefix(1)).uppercased()).bold().foregroundStyle(cream)
            }
        }.frame(width:38,height:38).background(orange).clipShape(Circle())
    }
}
struct Poster:View {
    var f:Film
    var width:CGFloat=94
    @State private var image:UIImage?
    static let cache:NSCache<NSString,UIImage> = {
        let store=NSCache<NSString,UIImage>()
        store.countLimit=50
        return store
    }()
    static let paths:[String:String]=(try? JSONDecoder().decode([String:String].self,from:Data(contentsOf:resource("posters.json")))) ?? [:]
    struct Summary:Decodable {
        struct Thumb:Decodable {let source:String}
        let thumbnail:Thumb?
        let description:String?
    }
    func fetch() async {
        image=nil
        let key=(f.id+(width>220 ? "_large":"")) as NSString
        if let hit=Self.cache.object(forKey:key){image=hit;return}
        for attempt in 0...2 {
            if Task.isCancelled {return}
            var address=Self.paths[f.id]
            if attempt>0 {
                guard !f.year.isEmpty else{return}
                let suffix=attempt==1 ? "_("+f.year+"_film)" : "_(film)"
                let title=f.title.replacingOccurrences(of:" ",with:"_")+suffix
                let url=URL(string:"https://en.wikipedia.org/api/rest_v1/page/summary/")!.appendingPathComponent(title)
                guard let result=try? await URLSession.shared.data(from:url),
                      let summary=try? JSONDecoder().decode(Summary.self,from:result.0),
                      summary.description?.contains(f.year)==true else {continue}
                address=summary.thumbnail?.source
            }
            guard let address,let url=URL(string:address),url.host=="upload.wikimedia.org",url.scheme=="https",
                  let response=try? await URLSession.shared.data(from:url),
                  let raw=UIImage(data:response.0),!Task.isCancelled else {continue}
            let small=await raw.byPreparingThumbnail(ofSize:width>220 ? CGSize(width:1000,height:1500):CGSize(width:420,height:630)) ?? raw
            Self.cache.setObject(small,forKey:key)
            if !Task.isCancelled {image=small}
            return
        }
    }
    var body:some View {
        ZStack {
            Color(red:0.22,green:0.12,blue:0.11)
            if let image {Image(uiImage:image).resizable().scaledToFill()}
            else {
                VStack(spacing:6){
                    Marquee()
                    Image(systemName:"sparkle").foregroundStyle(gold).font(.system(size:width/4))
                    Text(f.year).font(.system(size:width/10,weight:.bold,design:.monospaced)).tracking(2)
                    Text(f.title).font(.system(size:width/6,weight:.bold,design:.serif)).multilineTextAlignment(.center).lineLimit(4).minimumScaleFactor(0.6)
                }.foregroundStyle(cream).padding(6)
            }
        }.frame(width:width,height:width*1.5)
        .clipShape(RoundedRectangle(cornerRadius:5))
        .overlay(RoundedRectangle(cornerRadius:5).strokeBorder(ink.opacity(0.32)))
        .shadow(color:ink.opacity(0.24),radius:3,x:1,y:3)
        .accessibilityLabel(f.id).task(id:f.id){await fetch()}
    }
}

struct Room:Decodable {
    let code:String
    let host:Bool
    let members:[String]
    let deck:[String]?
    let position:Int
    let done:Int
    let winners:[String]?
}
extension Store {
    func night(_ op:String,code:String?=nil,like:Bool?=nil) async throws {
        let who=circle.handle
        var args:[String:Any]=["op":op]
        let id=code ?? room?.code
        if op != "create" {args["code"]=id}
        if op=="create" || op=="join" {args["choices"]=suggestions.map{$0.id}}
        if let like,let current=room {args["liked"]=like;args["pos"]=current.position}
        let data=try await raw("/rest/v1/rpc/popcorn_night",args)
        let value=try JSONDecoder().decode(Room.self,from:data)
        guard who==circle.handle,phase == .home else{return}
        if op=="read" && (room?.code != id || busy || Task.isCancelled) {return}
        room=value
        UserDefaults.standard.set(value.code,forKey:localKey+".room")
        tab=1
    }
}
struct NightScreen:View {
    @EnvironmentObject var s:Store
    @State private var input=""
    @State private var offset:CGFloat=0
    @State private var warning=""

    var parsed:String? {
        UUID(uuidString:clean(input).components(separatedBy:"/").last ?? "")?.uuidString
    }
    func vote(_ yes:Bool){
        offset=0
        s.run{try await s.night("vote",like:yes)}
    }
    var body:some View {
        ScrollView {
            VStack(spacing:18){
                ReelHeading("Movie Night")
                if let r=s.room,s.invite.isEmpty || s.invite==r.code {
                    Text(r.members.map{"@"+$0}.joined(separator:"  •  ")).font(.subheadline.bold())
                    if let winners=r.winners {
                        Text("Tonight’s top five").font(.title2.bold())
                        ForEach(winners.indices,id:\.self){i in
                            HStack{
                                Text("#\(i+1)").bold().foregroundStyle(orange)
                                MovieLink(f:s.film(winners[i]))
                                Spacer()
                            }.padding().background(stock,in:RoundedRectangle(cornerRadius:14))
                        }
                    } else if let deck=r.deck {
                        if r.position<deck.count {
                            card(s.film(deck[r.position]),r.position,deck.count)
                        } else {
                            Text("Your votes are in!").font(.title.bold())
                            Text("\(r.done) of \(r.members.count) finished. Results appear when everyone votes.")
                        }
                    } else {
                        let link="popcornmovies://night/"+r.code
                        Image(systemName:"ticket.fill").font(.largeTitle).foregroundStyle(orange)
                        Text("Invite friends before voting starts. Everyone needs Popcorn and an account.")
                        ShareLink(item:link,subject:Text("Popcorn Movie Night"),message:Text("Join my Movie Night in Popcorn")){Label("Share invite",systemImage:"square.and.arrow.up")}.buttonStyle(.borderedProminent)
                        Button("Copy invite code"){UIPasteboard.general.string=r.code}
                        if r.host {
                            Button("Start voting"){s.run{try await s.night("start")}}.buttonStyle(.bordered).disabled(r.members.count<2)
                        } else {Text("Waiting for the host to start…")}
                    }
                    Button("Back to Movie Night"){s.room=nil;s.invite="";input=""}.font(.footnote)
                } else {
                    lobby
                }
                if !warning.isEmpty {Text(warning).font(.footnote)}
            }.multilineTextAlignment(.center).padding()
        }.background(CinemaPaper())
        .onAppear{if !s.invite.isEmpty {input=s.invite}}
        .task(id:s.room?.code){
            while !Task.isCancelled && s.room != nil && s.room?.winners==nil {
                do {try await Task.sleep(for:.seconds(4))} catch {return}
                if !s.busy && s.tab==1 {
                    do {try await s.night("read");warning=""}
                    catch {warning=error.localizedDescription}
                }
            }
        }
    }
    var lobby:some View {
        VStack(spacing:18){
            Image(systemName:"person.3.fill").font(.largeTitle).foregroundStyle(orange)
            Text("Combine your picks, swipe together, and find five films for tonight.").font(.headline)
            Text("Your suggested titles help build the group ballot. Your ratings and individual votes stay private. Rooms last 24 hours.").font(.footnote)
            if s.suggestions.count<5 {ProgressView("Finding movies…")}
            if s.invite.isEmpty {
                Button("Create Movie Night"){s.run{try await s.night("create")}}.buttonStyle(.borderedProminent)
                if let last=UserDefaults.standard.string(forKey:s.localKey+".room"){
                    Button("Resume last room"){s.run{try await s.night("join",code:last)}}
                }
            }
            TextField("Paste invite link or code",text:$input).textFieldStyle(.roundedBorder).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Join Movie Night"){
                guard let parsed else{return}
                s.run{try await s.night("join",code:parsed);s.invite=""}
            }.buttonStyle(.bordered).disabled(parsed==nil)
            if !s.invite.isEmpty {Button("Cancel"){s.invite=""}}
        }.disabled(s.suggestions.count<5)
    }
    func card(_ f:Film,_ index:Int,_ count:Int)->some View {
        VStack(spacing:14){
            Text("VOTE \(index+1) OF \(count)").tracking(2).font(.caption)
            VStack(spacing:12){
                Poster(f:f,width:194)
                Text(f.id).font(.system(.title2,design:.serif,weight:.bold))
                Text(f.genre).font(.caption)
            }.padding().frame(maxWidth:.infinity).background(stock,in:RoundedRectangle(cornerRadius:20))
            .rotationEffect(.degrees(Double(offset)/16)).offset(x:offset)
            .simultaneousGesture(DragGesture(minimumDistance:20).onChanged{offset=$0.translation.width}.onEnded{v in
                if abs(v.translation.width)>70 {vote(v.translation.width>0)} else {offset=0}
            })
            HStack(spacing:22){
                Button("Pass",systemImage:"xmark"){vote(false)}.buttonStyle(.bordered)
                Button("Like",systemImage:"heart.fill"){vote(true)}.buttonStyle(.borderedProminent)
            }
        }
    }
}
