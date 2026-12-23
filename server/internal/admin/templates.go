package admin

// The pages: no JavaScript and no inline style, so the CSP stays
// default-src 'none' with the one stylesheet.
const pageTemplates = `
{{define "head"}}<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex"><title>BlackholeCast announcements</title>
<link rel="stylesheet" href="/admin.css"></head><body><main>
{{nav}}{{end}}
{{define "foot"}}</main></body></html>{{end}}

{{define "rows"}}{{if .}}<table><thead><tr><th>Id</th><th>Title</th><th>Kind</th><th>Starts</th><th>Ends</th><th></th></tr></thead><tbody>
{{range .}}<tr><td><code>{{.ID}}</code></td><td>{{.Title}}</td><td>{{.Kind}}{{if .Critical}} <strong class="critical">Critical</strong>{{end}}</td><td>{{.Starts}}</td><td>{{.Ends}}</td>
<td><a href="/announcements/{{.ID}}/edit">Edit</a> <a href="/announcements/{{.ID}}/delete">Delete</a></td></tr>
{{end}}</tbody></table>{{else}}<p class="none">None.</p>{{end}}{{end}}

{{define "list"}}{{template "head"}}
<h1>Announcements</h1>
<p>Signed in as {{emailOff}}{{.Email}}{{emailOn}}. Times are in Europe/Madrid. <a class="button" href="/announcements/new">New announcement</a></p>
<section id="current"><h2>Current</h2>{{template "rows" .Current}}</section>
<section id="scheduled"><h2>Scheduled</h2>{{template "rows" .Scheduled}}</section>
<section id="ended"><h2>Ended</h2>{{template "rows" .Ended}}</section>
{{template "foot"}}{{end}}

{{define "minbuild"}}{{template "head"}}
<h1>Minimum app build</h1>
<p>Signed in as {{emailOff}}{{.Email}}{{emailOn}}.</p>
<p>An app whose build is below the minimum of its platform gets a blocking "update required" screen on its next request to the server, until it is updated. 0 removes the minimum. The minimum cannot be above the highest build the server has seen for that platform. Apps already running may take up to a minute to be affected.</p>
{{if .Error}}<p class="error" id="err-min" role="alert">{{.Error}}</p>{{end}}
<table><thead><tr><th>Platform</th><th>Minimum build</th><th>Highest build seen</th><th>Set minimum</th></tr></thead><tbody>
{{$csrf := .CSRF}}{{range .Rows}}<tr><td><code>{{.Platform}}</code></td><td>{{.Minimum}}</td><td>{{.Seen}}</td>
<td><form method="post" action="/min-build"><input type="hidden" name="csrf" value="{{$csrf}}"><input type="hidden" name="platform" value="{{.Platform}}">
<input type="text" name="min_build" value="{{.Value}}" inputmode="numeric" aria-label="Minimum build for {{.Platform}}"> <button type="submit">Save</button></form></td></tr>
{{end}}</tbody></table>
{{template "foot"}}{{end}}

{{define "shares"}}{{template "head"}}
<h1>Shares</h1>
<p>Signed in as {{emailOff}}{{.Email}}{{emailOn}}.</p>
<p>Take a share link down by its code (the part after the host in the link, like <code>k7m2q9xwd</code>). Its page, its data and its cover then answer 410 Gone and the code is never used again.</p>
<h2>Daily cap</h2>
<p>The whole server creates at most this many new share links per UTC day; over it, new links are refused until midnight UTC (links that already exist keep working, and sharing an item that has a link still answers with it). One email goes to the report address the first time the cap is hit each day. A change applies to the next share link created.</p>
<p id="share-cap-today">New share links today (UTC): {{.Today}} of {{.Cap}}</p>
<form method="post" action="/shares/cap"><input type="hidden" name="csrf" value="{{.CSRF}}"><label>Daily cap <input type="text" name="daily_cap" value="{{.CapTyped}}" inputmode="numeric" maxlength="6"></label> <button type="submit">Save</button></form>
<h2>Take down a link</h2>
{{if .Done}}<p role="status">The share link was taken down. A copy cached before this may still be served: the page for up to five minutes, the cover for up to a day. If it is urgent, purge <code>https://share.blackholecast.com/&lt;code&gt;</code> and <code>https://share.blackholecast.com/&lt;code&gt;/cover</code> in Cloudflare.</p>{{end}}
{{if .Error}}<p class="error" id="err-code" role="alert">{{.Error}}</p>{{end}}
<form method="get" action="/shares/takedown"><label>Code <input type="text" name="code" value="{{.Code}}" maxlength="64" required></label> <button type="submit">Look up</button></form>
{{template "foot"}}{{end}}

{{define "loginmail"}}{{template "head"}}
<h1>Login emails</h1>
<p>Signed in as {{emailOff}}{{.Email}}{{emailOn}}.</p>
<p>Every sign-in code is an email through the mail provider, whose plan limits how many emails can be sent; this cap protects that quota (the App Store review account gets no email and is not counted). The whole server sends at most this many login code emails per UTC day; over it, sign-in codes are refused until midnight UTC (people who already have a code can still use it). One email goes to the report address when 80 % of the cap is reached and another when it is hit, each at most once a day. The default is 80, sized for a plan of 100 emails a day: set it to fit your plan, leaving room for the daily report and these alerts. A change applies to the next code requested.</p>
<p id="login-mail-today">Login code emails today (UTC): {{.Today}} of {{.Cap}}</p>
{{if .Error}}<p class="error" id="err-cap" role="alert">{{.Error}}</p>{{end}}
<form method="post" action="/login-mail/cap"><input type="hidden" name="csrf" value="{{.CSRF}}"><label>Daily cap <input type="text" name="daily_cap" value="{{.CapTyped}}" inputmode="numeric" maxlength="6"></label> <button type="submit">Save</button></form>
{{template "foot"}}{{end}}

{{define "takedown"}}{{template "head"}}
<h1>Take down share</h1>
<p>Take down <code>{{.Code}}</code>: {{.Kind}} <strong>{{.Title}}</strong>{{if .Podcast}} (podcast: {{.Podcast}}){{end}}? Its page, data and cover answer 410 Gone from now on and the code is never used again. A copy cached before this may still be served: the page for up to five minutes, the cover for up to a day, in browsers and in Cloudflare. If it is urgent, purge <code>https://share.blackholecast.com/{{.Code}}</code> and <code>https://share.blackholecast.com/{{.Code}}/cover</code> in Cloudflare. This cannot be undone.</p>
<form method="post" action="/shares/takedown"><input type="hidden" name="csrf" value="{{.CSRF}}"><input type="hidden" name="code" value="{{.Code}}">
<button type="submit">Take down</button> <a href="/shares">Cancel</a></form>
{{template "foot"}}{{end}}

{{define "confirm"}}{{template "head"}}
<h1>Delete announcement</h1>
<p>Delete <code>{{.ID}}</code> ({{.Title}})? Apps that already loaded it may keep showing it for up to a minute. This cannot be undone.</p>
<form method="post" action="/announcements/{{.ID}}/delete"><input type="hidden" name="csrf" value="{{.CSRF}}">
<button type="submit">Delete</button> <a href="/">Cancel</a></form>
{{template "foot"}}{{end}}

{{define "form"}}{{template "head"}}
<h1>{{.Heading}}</h1>
<p>Times are in {{.Zone}}. Spanish and Catalan are optional (title and text together); English is the fallback.</p>
<form method="post" action="{{.Action}}">
<input type="hidden" name="csrf" value="{{.CSRF}}">
{{$e := .Errors}}
<div class="field">{{if .Editing}}<p>Id: <code>{{.Form.ID}}</code></p>{{else}}<label>Id <input type="text" name="id" value="{{.Form.ID}}" maxlength="64" required></label>{{with index $e "id"}}<p class="error" id="err-id" role="alert">{{.}}</p>{{end}}{{end}}</div>
<div class="field"><label>Kind <select name="kind">{{$k := .Form.Kind}}{{range .Kinds}}<option value="{{.}}"{{if eq . $k}} selected{{end}}>{{.}}</option>{{end}}</select></label>{{with index $e "kind"}}<p class="error" id="err-kind" role="alert">{{.}}</p>{{end}}</div>
<div class="field"><label><input type="checkbox" name="critical" value="on"{{if .Form.Critical}} checked{{end}}> Critical (a banner that cannot be dismissed)</label></div>
<div class="field"><label>Starts <input type="datetime-local" name="starts_at" value="{{.Form.StartsAt}}" required></label>{{with index $e "starts_at"}}<p class="error" id="err-starts_at" role="alert">{{.}}</p>{{end}}</div>
<div class="field"><label>Ends <input type="datetime-local" name="ends_at" value="{{.Form.EndsAt}}" required></label>{{with index $e "ends_at"}}<p class="error" id="err-ends_at" role="alert">{{.}}</p>{{end}}</div>
<div class="field"><label>Title (English) <input type="text" name="title_en" value="{{.Form.TitleEN}}" maxlength="80" required></label>{{with index $e "title_en"}}<p class="error" id="err-title_en" role="alert">{{.}}</p>{{end}}</div>
<div class="field"><label>Text (English) <textarea name="body_en" rows="4" maxlength="500" required>{{.Form.BodyEN}}</textarea></label>{{with index $e "body_en"}}<p class="error" id="err-body_en" role="alert">{{.}}</p>{{end}}</div>
<div class="field"><label>Title (Spanish) <input type="text" name="title_es" value="{{.Form.TitleES}}" maxlength="80"></label>{{with index $e "title_es"}}<p class="error" id="err-title_es" role="alert">{{.}}</p>{{end}}</div>
<div class="field"><label>Text (Spanish) <textarea name="body_es" rows="4" maxlength="500">{{.Form.BodyES}}</textarea></label>{{with index $e "body_es"}}<p class="error" id="err-body_es" role="alert">{{.}}</p>{{end}}</div>
<div class="field"><label>Title (Catalan) <input type="text" name="title_ca" value="{{.Form.TitleCA}}" maxlength="80"></label>{{with index $e "title_ca"}}<p class="error" id="err-title_ca" role="alert">{{.}}</p>{{end}}</div>
<div class="field"><label>Text (Catalan) <textarea name="body_ca" rows="4" maxlength="500">{{.Form.BodyCA}}</textarea></label>{{with index $e "body_ca"}}<p class="error" id="err-body_ca" role="alert">{{.}}</p>{{end}}</div>
<div class="field"><label>Link (https, optional) <input type="text" name="link" value="{{.Form.Link}}" maxlength="2048"></label>{{with index $e "link"}}<p class="error" id="err-link" role="alert">{{.}}</p>{{end}}</div>
<fieldset class="field"><legend>Platforms (none checked = all)</legend>{{$p := .Form.Platforms}}{{range .Platforms}}<label><input type="checkbox" name="platforms" value="{{.}}"{{if index $p .}} checked{{end}}> {{.}}</label> {{end}}{{with index $e "platforms"}}<p class="error" id="err-platforms" role="alert">{{.}}</p>{{end}}</fieldset>
<div class="field"><label>Lowest build (optional) <input type="text" name="min_build" value="{{.Form.MinBuild}}" inputmode="numeric"></label>{{with index $e "min_build"}}<p class="error" id="err-min_build" role="alert">{{.}}</p>{{end}}</div>
<div class="field"><label>Highest build (optional) <input type="text" name="max_build" value="{{.Form.MaxBuild}}" inputmode="numeric"></label>{{with index $e "max_build"}}<p class="error" id="err-max_build" role="alert">{{.}}</p>{{end}}</div>
<div class="field"><label>Languages (optional, comma-separated codes such as en, es) <input type="text" name="languages" value="{{.Form.Languages}}"></label>{{with index $e "languages"}}<p class="error" id="err-languages" role="alert">{{.}}</p>{{end}}</div>
<button type="submit">Save</button> <a href="/">Cancel</a>
</form>
{{template "foot"}}{{end}}
`

const stylesheet = `body{font-family:system-ui,sans-serif;margin:0;background:#f6f6f8;color:#1b1b1f}
main{max-width:60rem;margin:0 auto;padding:1.5rem}
table{border-collapse:collapse;width:100%;background:#fff}
th,td{text-align:left;padding:.4rem .6rem;border-bottom:1px solid #ddd}
.critical{color:#b00020}
.none{color:#666}
.field{margin:.8rem 0}
label{display:block}
input[type=text],input[type=datetime-local],select,textarea{display:block;width:100%;max-width:36rem;box-sizing:border-box;padding:.4rem}
fieldset label{display:inline-block;margin-right:1rem}
.error{color:#b00020;margin:.2rem 0}
a.button,button{background:#3b3bd6;color:#fff;border:0;padding:.5rem 1rem;border-radius:.3rem;text-decoration:none;font-size:1rem}
`
