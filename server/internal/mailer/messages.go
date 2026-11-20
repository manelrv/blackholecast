package mailer

import (
	"html"
	"strings"
)

type texts struct {
	subject string // %s is replaced by the code
	intro   string
	expiry  string
	ignore  string
}

var catalog = map[string]texts{
	"en": {"Your BlackholeCast code: %s", "Your BlackholeCast code is %s.", "It expires in 10 minutes.", "If you did not ask for it, you can ignore this email."},
	"es": {"Tu código de BlackholeCast: %s", "Tu código de BlackholeCast es %s.", "Caduca en 10 minutos.", "Si no lo has pedido, puedes ignorar este correo."},
	"ca": {"El teu codi de BlackholeCast: %s", "El teu codi de BlackholeCast és %s.", "Caduca d'aquí a 10 minuts.", "Si no l'has demanat, pots ignorar aquest correu."},
}

// LoginCode renders the sign-in email for locale (en, es or ca; a region
// suffix such as es-ES or es_MX is ignored; anything else is English).
func LoginCode(locale, code string) (subject, text, htmlBody string) {
	l := strings.ToLower(locale)
	if i := strings.IndexAny(l, "-_"); i >= 0 {
		l = l[:i]
	}
	t, ok := catalog[l]
	if !ok {
		l, t = "en", catalog["en"]
	}
	fill := func(s string) string { return strings.ReplaceAll(s, "%s", code) }
	subject = fill(t.subject)
	text = fill(t.intro) + "\n\n" + t.expiry + " " + t.ignore + "\n"
	e := html.EscapeString
	htmlBody = `<!doctype html><html lang="` + l + `"><body style="font-family:sans-serif">` +
		`<p>` + e(fill(t.intro)) + `</p>` +
		`<p style="font-size:28px;letter-spacing:4px"><strong>` + e(code) + `</strong></p>` +
		`<p>` + e(t.expiry) + ` ` + e(t.ignore) + `</p></body></html>`
	return subject, text, htmlBody
}
