"""Rebuild flowkeeper.workflow.json from src/prepare-files.js (deterministic node ids)."""
import json,os,uuid
ROOT=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
code=open(os.path.join(ROOT,'src','prepare-files.js')).read()
U=lambda s:str(uuid.uuid5(uuid.NAMESPACE_URL,'flowkeeper/'+s))
gh_headers={"parameters":[{"name":"Accept","value":"application/vnd.github+json"},{"name":"X-GitHub-Api-Version","value":"2022-11-28"},{"name":"User-Agent","value":"flowkeeper"}]}
nodes=[
 {"id":U("trigger"),"name":"Every night","type":"n8n-nodes-base.scheduleTrigger","typeVersion":1.2,"position":[0,0],
  "parameters":{"rule":{"interval":[{"field":"cronExpression","expression":"0 2 * * *"}]}}},
 {"id":U("manual"),"name":"Run manually","type":"n8n-nodes-base.manualTrigger","typeVersion":1,"position":[0,200],"parameters":{}},
 {"id":U("config"),"name":"Config","type":"n8n-nodes-base.set","typeVersion":3.4,"position":[220,100],
  "parameters":{"mode":"manual","includeOtherFields":False,"options":{},"assignments":{"assignments":[
   {"id":U("a1"),"name":"n8nBaseUrl","type":"string","value":"https://n8n.example.com"},
   {"id":U("a2"),"name":"githubOwner","type":"string","value":"your-github-user"},
   {"id":U("a3"),"name":"githubRepo","type":"string","value":"n8n-workflows-backup"},
   {"id":U("a4"),"name":"githubBranch","type":"string","value":"main"},
   {"id":U("a5"),"name":"folder","type":"string","value":"workflows"},
   {"id":U("a6"),"name":"keepActive","type":"boolean","value":True},
   {"id":U("a7"),"name":"deleteRemoved","type":"boolean","value":True}]}}},
 {"id":U("list"),"name":"List repo folder","type":"n8n-nodes-base.httpRequest","typeVersion":4.2,"position":[440,100],
  "alwaysOutputData":True,"onError":"continueRegularOutput",
  "notes":"GitHub credential: Header Auth, name 'Authorization', value 'Bearer <fine-grained token with Contents: read & write>'. A 404 (folder not created yet) is fine.",
  "parameters":{"method":"GET","url":"=https://api.github.com/repos/{{ $json.githubOwner }}/{{ $json.githubRepo }}/contents/{{ $json.folder }}",
   "authentication":"genericCredentialType","genericAuthType":"httpHeaderAuth",
   "sendQuery":True,"queryParameters":{"parameters":[{"name":"ref","value":"={{ $json.githubBranch }}"}]},
   "sendHeaders":True,"headerParameters":gh_headers,"options":{}}},
 {"id":U("fetch"),"name":"Fetch workflows","type":"n8n-nodes-base.httpRequest","typeVersion":4.2,"position":[660,100],
  "executeOnce":True,
  "notes":"n8n credential: Header Auth, name 'X-N8N-API-KEY', value = an n8n API key (Settings > n8n API).",
  "parameters":{"method":"GET","url":"={{ $('Config').first().json.n8nBaseUrl.replace(/\\/+$/, '') }}/api/v1/workflows",
   "authentication":"genericCredentialType","genericAuthType":"httpHeaderAuth",
   "sendQuery":True,"queryParameters":{"parameters":[{"name":"limit","value":"100"}]},
   "options":{"pagination":{"pagination":{"parameters":{"parameters":[{"name":"cursor","value":"={{ $response.body.nextCursor }}"}]},
     "paginationCompleteWhen":"other","completeExpression":"={{ !$response.body.nextCursor }}","limitPagesFetched":True,"maxRequests":50}}}}},
 {"id":U("prep"),"name":"Prepare files","type":"n8n-nodes-base.code","typeVersion":2,"position":[880,100],
  "parameters":{"jsCode":code}},
 {"id":U("if"),"name":"Anything to commit?","type":"n8n-nodes-base.if","typeVersion":2.2,"position":[1100,100],
  "parameters":{"conditions":{"options":{"caseSensitive":True,"leftValue":"","typeValidation":"strict","version":2},"combinator":"and",
   "conditions":[{"id":U("c1"),"leftValue":"={{ $json.method }}","rightValue":"NONE","operator":{"type":"string","operation":"notEquals"}}]},"options":{}}},
 {"id":U("commit"),"name":"Commit file","type":"n8n-nodes-base.httpRequest","typeVersion":4.2,"position":[1320,0],
  "notes":"Same GitHub credential as 'List repo folder'. Batch size 1 avoids 409 conflicts between commits.",
  "parameters":{"method":"={{ $json.method }}",
   "url":"=https://api.github.com/repos/{{ $('Config').first().json.githubOwner }}/{{ $('Config').first().json.githubRepo }}/contents/{{ $json.path }}",
   "authentication":"genericCredentialType","genericAuthType":"httpHeaderAuth",
   "sendHeaders":True,"headerParameters":gh_headers,
   "sendBody":True,"specifyBody":"json","jsonBody":"={{ JSON.stringify($json.body) }}",
   "options":{"batching":{"batch":{"batchSize":1,"batchInterval":300}}}}},
 {"id":U("noop"),"name":"No change","type":"n8n-nodes-base.noOp","typeVersion":1,"position":[1320,200],"parameters":{}},
]
m=lambda t:{"main":[[{"node":t,"type":"main","index":0}]]}
conn={"Every night":m("Config"),"Run manually":m("Config"),"Config":m("List repo folder"),"List repo folder":m("Fetch workflows"),
 "Fetch workflows":m("Prepare files"),"Prepare files":m("Anything to commit?"),
 "Anything to commit?":{"main":[[{"node":"Commit file","type":"main","index":0}],[{"node":"No change","type":"main","index":0}]]}}
wf={"name":"Flowkeeper - nightly n8n workflows backup to GitHub","nodes":nodes,"connections":conn,
 "settings":{"executionOrder":"v1","saveDataSuccessExecution":"none","saveManualExecutions":True,"executionTimeout":900},
 "pinData":{},"tags":[]}
with open(os.path.join(ROOT,'flowkeeper.workflow.json'),'w') as f:
    json.dump(wf,f,indent=2,ensure_ascii=False); f.write('\n')
