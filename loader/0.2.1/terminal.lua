-- Toon Magic Card Forge 0.2.0 - portable, read-only link loader.
-- No Global edits, arbitrary remote scripts or automatic updates.
local BASE = "https://theplanarfoundry.com"
local busy = false
local serial = 0
local requestGeneration = 0
-- Handheld LCD UI: short status strings, native TTS text for dynamic content.
local forgeUIReady=false
local entered=""
local history={}
local historyIndex=0
local lastStatus="READY"
local lastDetail="Paste a deck link"
local uiMode="status"
local booting=false
local function lcd(label,detail)
  if forgeUIReady then
    pcall(function() self.editButton({index=0,label=label,tooltip=detail or label}) end)
  end
end
local function setStatus(label,detail)
  lastStatus=label; lastDetail=detail or label; uiMode="status";booting=false
  lcd(label,lastDetail)
end
local function remember(link)
  for i=#history,1,-1 do if history[i]==link then table.remove(history,i) end end
  table.insert(history,1,link)
  if #history>5 then table.remove(history) end
  historyIndex=0
end
local function tell(c,m)
  Player[c].broadcast("[Toon Magic Card Forge] "..m,{0.8,0.9,1})
  if not forgeUIReady then return end
  local status="CHECK CHAT"
  if m:find("Imported ",1,true)==1 then status="LOADED"
  elseif m:find("Warning:",1,true)==1 then status="WARNING"
  elseif m:find("timed out",1,true) then status="TIMEOUT"
  elseif m:find("Another import",1,true)==1 or m:find("Import in progress",1,true)==1 then
    return -- Preserve active animation and status.
  elseif m:find("Import failed",1,true)==1 then status="FAILED"
  elseif m:find("Paste a deck link",1,true)==1 then status="PASTE URL"
  elseif m:find("Use a Planar",1,true)==1 then status="BAD LINK" end
  setStatus(status,m)
end
local function animate(generation,frame)
  if not busy or requestGeneration~=generation or not forgeUIReady then return end
  local dots=string.rep(".",frame%4)
  lcd("LOAD"..dots,"Fetching and validating deck data")
  Wait.time(function() animate(generation,frame+1) end,0.45)
end
local function imageOK(s)
  if type(s)~="string" or #s>1000 or s:find("%s") then return false end
  local h=s:match("^https://([^/]+)/")
  if h=="wsrv.nl" then
    local path=s:match("^https://wsrv%.nl/%?url=cards%.scryfall%.io/normal/([a-z]+)/([a-f0-9])/([a-f0-9])/([a-f0-9%-]+)%.jpg$")
    return path=="front" or path=="back"
  end
  return h=="theplanarfoundry.com" or h=="raw.githubusercontent.com" or h=="cards.scryfall.io" or h=="img.klrmngr.com" or h=="steamusercontent-a.akamaihd.net" or h=="steamusercontent.com" or h=="steamuserimages-a.akamaihd.net"
end
local function txt(s,n) return type(s)=="string" and #s<=n and not s:find("%z") end
function forgeValidate(m)
  if type(m)~="table" or (m.schema~="toon-magic-card-forge/1" and m.schema~="toon-magic-card-forge/2") or not txt(m.name,150) or not imageOK(m.back) or type(m.cards)~="table" then return nil,"Unsupported or invalid manifest" end
  local groups={main={},commander={},tokens={},sideboard={}}
  local count=0
  local rows=0
  for k in pairs(m.cards) do
    if type(k)~="number" or k%1~=0 or k<1 or k>#m.cards then return nil,"Invalid cards array" end
    rows=rows+1
  end
  if rows~=#m.cards then return nil,"Sparse cards array" end
  for _,v in ipairs(m.cards) do
    if type(v)~="table" or not groups[v.zone] or not txt(v.name,200) or v.name=="" or v.name:find("[\r\n]") or not txt(v.type_line,200) or v.type_line:find("[\r\n]") or not txt(v.oracle_text,6000) or not imageOK(v.face) or type(v.cmc)~="number" or v.cmc<0 or v.cmc>100 or v.cmc%1~=0 or type(v.qty)~="number" or v.qty<1 or v.qty%1~=0 or v.qty>250 then return nil,"Invalid card row" end
    if v.alternate~=nil then
      local a=v.alternate
      if m.schema~="toon-magic-card-forge/2" or type(a)~="table" or not txt(a.name,200) or a.name=="" or a.name:find("[\r\n]") or not txt(a.type_line,200) or a.type_line:find("[\r\n]") or not txt(a.oracle_text,6000) or not imageOK(a.face) then return nil,"Invalid alternate face" end
      if v.zone=="tokens" then return nil,"Alternate token faces not supported yet" end
    end
    count=count+v.qty; if count>300 then return nil,"Too many cards" end
    for _=1,v.qty do table.insert(groups[v.zone],v) end
  end
  if count==0 then return nil,"No cards" end
  return groups
end
local function transform() return {posX=0,posY=0,posZ=0,rotX=0,rotY=0,rotZ=0,scaleX=1,scaleY=1,scaleZ=1} end
function forgeObjects(m)
  local g,err=forgeValidate(m); if not g then return nil,err end
  local result={}
  -- Include alternate state IDs and nested cards in existing decks.
  local max=0
  local function scan(d)
    if type(d)~="table" then return end
    for k in pairs(d.CustomDeck or {}) do max=math.max(max,tonumber(k) or 0) end
    if type(d.CardID)=="number" then max=math.max(max,math.floor(d.CardID/100)) end
    for _,v in pairs(d.States or {}) do scan(v) end
    for _,v in ipairs(d.ContainedObjects or {}) do scan(v) end
  end
  for _,o in ipairs(getAllObjects()) do
    if o.type=="Card" or o.type=="Deck" then
      local ok,d=pcall(function() return o.getData() end)
      if ok then scan(d) end
    end
  end
  serial=math.max(serial,max)
  if serial>21474833-600 then return nil,"CardID allocation limit" end
  local function face(v,cmc)
    serial=serial+1
    local id=serial
    return {Name="Card",Transform=transform(),Nickname=v.name.."\n"..v.type_line.." "..string.format("%d",cmc).."CMC",Description=v.oracle_text,CardID=id*100,CustomDeck={[tostring(id)]={FaceURL=v.face,BackURL=m.back,NumWidth=1,NumHeight=1,Type=0,BackIsHidden=true,UniqueBack=false}},Tags={"ToonMagicCardForge"},LuaScript="",LuaScriptState="",XmlUI=""}
  end
  local function card(v)
    local c=face(v,v.cmc)
    if v.alternate then
      -- Both states use the same concealed card back; the second face is a TTS state, not the physical back.
      local alt=face(v.alternate,v.cmc)
      alt.Transform.posY=1
      alt.Transform.rotY=180
      c.States={["2"]=alt}
    end
    return c
  end
  for _,zone in ipairs({"commander","main","tokens","sideboard"}) do
    local list=g[zone]
    if #list>0 then
      local cards,ids,defs={},{},{}
      for _,v in ipairs(list) do
        local c=card(v); table.insert(cards,c); table.insert(ids,c.CardID)
        for k,d in pairs(c.CustomDeck) do defs[k]=d end
      end
      local d=cards[1]
      if #cards>1 then
        for _,c in ipairs(cards) do c.CustomDeck=nil end
        d={Name="Deck",Transform=transform(),Nickname=m.name.." - "..zone,DeckIDs=ids,CustomDeck=defs,ContainedObjects=cards,Tags={"ToonMagicCardForge"}}
      end
      table.insert(result,{zone=zone,data=d,count=#cards})
    end
  end
  return result
end
function forgePlanar(detail,manifest)
  if type(detail)~="table" or type(manifest)~="table" or manifest.schema~="planar-foundry.tts-deck/3" or detail.deck_id~=manifest.deck_id or type(detail.entries)~="table" or type(manifest.zones)~="table" then return nil,"Invalid Planar Foundry response" end
  local m={schema="toon-magic-card-forge/1",name=manifest.name,back=manifest.card_back_url,cards={}}
  local known={}
  for _,e in ipairs(detail.entries) do
    if type(e.card)=="table" then known[e.ref_id]=e.card end
  end
  local missing=0
  for zone,rows in pairs(manifest.zones) do
    if zone~="main" and zone~="commander" and zone~="tokens" and zone~="sideboard" then return nil,"Unsupported zone: "..tostring(zone) end
    for _,v in ipairs(rows) do
      if v.double_faced or (v.layout and v.layout~="normal" and v.layout~="token") then return nil,"Multi-face layouts from Planar Foundry not yet supported; use native Forge v2 manifest" end
      local c=known[v.card_id] or {}
      local oracle=c.oracle_text or c.rules_text
      if type(oracle)~="string" then missing=missing+1; oracle="[Metadata not supplied by provider - read printed card.]" end
      if type(c.mana_value)~="number" and zone~="tokens" then return nil,"Missing mana value: "..tostring(v.name) end
      table.insert(m.cards,{zone=zone,name=v.name,type_line=v.type_line or "",cmc=c.mana_value or 0,oracle_text=oracle,face=v.front_image_url,qty=v.quantity})
    end
  end
  return m,nil,missing
end
local function request(url,cb)
  WebRequest.get(url,function(r)
    if r.is_error or (r.response_code and r.response_code>=400) or type(r.text)~="string" or #r.text>2000000 then cb(nil,"HTTP/network failure"); return end
    local ok,v=pcall(JSON.decode,r.text); if not ok then cb(nil,"Invalid JSON"); return end
    cb(v)
  end)
end
function forgeParseLink(url)
  local id=url:match("^https://theplanarfoundry%.com/decks/(dck_[0-9a-f]+)/?$")
  if id and #id==36 then return "planar",id end
  if url:match("^https://raw%.githubusercontent%.com/[%w_.%-]+/[%w_.%-]+/[%w_.%-%/]+%.json$") then return "native",url end
  return nil
end
function onChat(msg,p)
  local url=msg:match("^!forge%s+(%S+)%s*$")
  if not url then return end
  local color=p.color
  if color=="Grey" or color=="Black" then tell(color,"Take a player seat first."); return false end
  local kind,ref=forgeParseLink(url)
  if not kind then tell(color,"Use a Planar Foundry deck link or a Forge JSON link on raw.githubusercontent.com."); return false end
  if busy then tell(color,"Another import is running."); return false end
  busy=true
  requestGeneration=requestGeneration+1
  local generation=requestGeneration
  if forgeUIReady then uiMode="status";booting=false;animate(generation,1) end
  Wait.time(function()
    if busy and requestGeneration==generation then
      busy=false; requestGeneration=requestGeneration+1; tell(color,"Import timed out; retry.")
    end
  end,45)
  local pos=p.getPointerPosition(); local yaw=p.getPointerRotation()
  local function finish(m,err,missing)
    if not busy or requestGeneration~=generation then return end
    local spawned={}
    local ok,why=pcall(function()
      if not m then error(err or "No manifest") end
      local objects,e=forgeObjects(m); if not objects then error(e) end
      for i,z in ipairs(objects) do
        local at=type(p)=="table" and rawget(p,"forgeZonePosition") and p.forgeZonePosition(i) or {pos.x+(i-1)*3.5,pos.y,pos.z}
        local o=spawnObjectData({data=z.data,position={at.x or at[1],(at.y or at[2])+2,at.z or at[3]},rotation={0,yaw,z.zone=="main" and 180 or 0}})
        if not o then error("Spawn failed: "..z.zone) end
        table.insert(spawned,o)
      end
      if forgeUIReady then remember(url) end
      tell(color,"Imported "..m.name.." ("..#objects.." zones).")
      if missing and missing>0 then tell(color,"Warning: "..missing.." card rows lack rule text from provider.") end
    end)
    busy=false
    if not ok then
      for _,o in ipairs(spawned) do pcall(function() o.destruct() end) end
      tell(color,"Import failed: "..tostring(why))
    end
  end
  if kind=="native" then request(ref,finish)
  else
    local base=BASE.."/api/v1/decks/"..ref
    request(base.."/tts?importer=1.0.2",function(m,e)
      if not m then finish(nil,e); return end
      request(base,function(d,de)
        if not d then finish(nil,de); return end
        local ok,a,b,c=pcall(forgePlanar,d,m)
        if ok then finish(a,b,c) else finish(nil,a) end
      end)
    end)
  end
  return false
end

-- Shared on-table input, successful public links kept only in this object session.
local function allowed(color,alt)
  return not alt and color~="Grey" and color~="Black"
end
local function canEdit(color,alt)
  if not allowed(color,alt) then return false end
  if busy then tell(color,"Import in progress.");return false end
  booting=false
  return true
end
function forgeInput(obj,color,value,editing)
  if not allowed(color,false) or busy then return end
  if type(value)=="string" and #value<=1000 then
    entered=value;historyIndex=0;setStatus(value=="" and "READY" or "A: IMPORT","A or START imports the entered deck link")
  end
end
function forgeScreen(obj,color,alt)
  if not allowed(color,alt) or busy then return end
  booting=false
  uiMode="status";lcd(lastStatus,lastDetail)
end
function forgePressA(obj,color,alt)
  if not canEdit(color,alt) then return end
  local first,last=1,#entered
  while first<=last and entered:byte(first)<=32 do first=first+1 end
  while last>=first and entered:byte(last)<=32 do last=last-1 end
  local link=entered:sub(first,last)
  if link=="" then tell(color,"Paste a deck link into the display first.");return end
  local dest=self.positionToWorld({-0.4,0,5.2})
  onChat("!forge "..link,{color=color,getPointerPosition=function()return dest end,getPointerRotation=function()return self.getRotation().y end,forgeZonePosition=function(i) return self.positionToWorld({-0.4-(i-1)*3.5,0,5.2}) end})
end
function forgePressB(obj,color,alt)
  if not canEdit(color,alt) then return end
  entered="";historyIndex=0
  self.editInput({index=0,value=""})
  setStatus("READY","Paste a deck link")
end
local function historyMove(color,alt,step)
  if not canEdit(color,alt) then return end
  if #history==0 then lcd("NO HISTORY","Successful deck links appear here in this session.");uiMode="history";return end
  -- Never replace a typed URL by surprise; B clears the draft before recall.
  if historyIndex==0 and entered~="" then
    lcd("B: CLEAR","Clear the current link with B before recalling a previous deck.");return
  end
  historyIndex=math.max(1,math.min(#history,historyIndex+step))
  entered=history[historyIndex]
  self.editInput({index=0,value=entered})
  uiMode="history";lcd("LINK "..historyIndex.."/"..#history,"A or START imports the recalled link")
end
function forgeUp(obj,color,alt) historyMove(color,alt,1) end
function forgeDown(obj,color,alt) historyMove(color,alt,-1) end
function forgeLeft(obj,color,alt)
  if not canEdit(color,alt) then return end
  uiMode="status";lcd(lastStatus,lastDetail)
end
function forgeRight(obj,color,alt)
  if not canEdit(color,alt) then return end
  uiMode="history";lcd("RECENT "..#history,"B clears current link; up/down recall successful links from this session.")
end
function forgeSelect(obj,color,alt)
  if not canEdit(color,alt) then return end
  if uiMode=="help" then uiMode="status";lcd(lastStatus,lastDetail)
  else uiMode="help";lcd("A: LOAD","A / START: Import | B: Clear | Up/Down: Recall | Left: Status | Right: History | SELECT: Help") end
end
function forgeStart(obj,color,alt) forgePressA(obj,color,alt) end
function onLoad()
  self.setName("Toon Magic Card Forge - Game Boy")
  self.setDescription("A / START: Import | B: Clear | Up/Down: Recent links | Left: Status | Right: History | SELECT: Help\\nPaste deck URL on LCD or use !forge <deck link>. Keep the area in front clear. Local model.")
  self.clearButtons(); self.clearInputs()
  local green={0.57,0.64,0.35,1};local ink={0.15,0.20,0.09,1}
  self.createButton({click_function="forgeScreen",function_owner=self,label="TOON FORGE",position={0.017,0.59,-1.40},width=690,height=170,font_size=83,color=green,font_color=ink,tooltip="Click to show status"})
  self.createInput({input_function="forgeInput",function_owner=self,label="Paste deck URL",position={0.017,0.59,-0.86},width=690,height=280,font_size=60,color=green,font_color=ink,alignment=2,validation=1,tooltip="Paste the deck link, then click A or START"})
  local function key(fn,x,z,w,height,tip,y)
    self.createButton({click_function=fn,function_owner=self,label="",position={(x-45)/30,y or 0.65,(z-74)/30},width=w,height=height,font_size=80,color={1,1,1,0.01},tooltip=tip})
  end
  key("forgePressA",73,91,340,340,"A - Import deck")
  key("forgePressB",55,103,340,340,"B - Clear link")
  key("forgeUp",22,91,120,110,"Up - Older recent link")
  key("forgeDown",22,107,120,110,"Down - Newer recent link")
  key("forgeLeft",14,99,110,120,"Left - Status")
  key("forgeRight",30,99,110,120,"Right - Recent links")
  key("forgeSelect",33,124,210,100,"SELECT - Help",0.60)
  key("forgeStart",48,120,210,100,"START - Import deck",0.60)
  forgeUIReady=true;booting=true
  Wait.time(function() if booting then booting=false;setStatus("READY","Paste a deck link") end end,1.3)
end
