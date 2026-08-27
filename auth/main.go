package main

import (
	"errors"
	"fmt"
	"net"
	"os"
	"strings"

	"github.com/msteinert/pam"
)

const pamService = "hysteria-auth"

func fail(msg string) {
	fmt.Println(msg)
	os.Exit(1)
}

func main() {
	// Hysteria v1 external auth calls:
	// authSSH <addr> <payload> <send> <recv>
	if len(os.Args) != 5 {
		fail("argumentos invalidos")
	}

	addr := os.Args[1]
	payload := os.Args[2]

	// Credential format: username:password
	// Split only once so the password may itself contain ':'.
	parts := strings.SplitN(payload, ":", 2)
	if len(parts) != 2 || parts[0] == "" || parts[1] == "" {
		fail("credenciales invalidas")
	}

	username := parts[0]
	password := parts[1]

	// Do not expose the root account through the tunnel authenticator.
	if username == "root" {
		fail("autenticacion rechazada")
	}

	conversation := func(style pam.Style, msg string) (string, error) {
		switch style {
		case pam.PromptEchoOff:
			return password, nil
		case pam.PromptEchoOn:
			return username, nil
		case pam.ErrorMsg, pam.TextInfo:
			return "", nil
		default:
			return "", errors.New("tipo de conversacion PAM no soportado")
		}
	}

	tx, err := pam.StartFunc(pamService, username, conversation)
	if err != nil {
		fail("autenticacion fallida")
	}

	// Tell PAM where the request came from when possible.
	if host, _, err := net.SplitHostPort(addr); err == nil && host != "" {
		_ = tx.SetItem(pam.Rhost, host)
	}

	// Validate the Linux/PAM password.
	if err := tx.Authenticate(pam.DisallowNullAuthtok); err != nil {
		fail("usuario o clave incorrectos")
	}

	// Validate the state of the Linux account. This is NOT an expiration
	// of authSSH itself. It lets Linux reject disabled/expired user accounts.
	if err := tx.AcctMgmt(pam.Silent); err != nil {
		fail("cuenta no disponible o expirada")
	}

	fmt.Println("autenticacion exitosa")
}
