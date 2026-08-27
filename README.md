# UDPHysteriaV1_Ssh

Servidor **Hysteria v1.3.5** para Ubuntu con autenticacion de usuarios Linux mediante PAM.

## Caracteristicas

- Hysteria v1.3.5.
- Autenticacion externa propia en Go + PAM.
- Formato de cliente: `usuario:contraseña`.
- Respeta bloqueo/expiracion individual de las cuentas Linux mediante `pam_acct_mgmt()`.
- El autenticador **no tiene expiracion propia**, licencia, HWID, IP-lock ni archivo remoto `expira`.
- Rechaza el usuario `root` en el autenticador UDP.
- OBFS aleatorio en cada instalacion.
- Puerto real predeterminado: `36712/UDP`.
- Redirect/port hopping predeterminado: `10000:65000/UDP -> 36712`.
- Certificado autofirmado.
- Servicio systemd con reinicio automatico.
- Menu interactivo `hysteria-menu`.

## Instalacion rapida

Como `root` en Ubuntu 22.04/24.04 amd64:

```bash
wget -qO install.sh https://raw.githubusercontent.com/teamhz/UDPHysteriaV1_Ssh/main/install.sh && chmod +x install.sh && ./install.sh
```

El instalador pide:

1. Dominio o IP del VPS.
2. Puerto real (Enter conserva `36712`).

Al terminar muestra el OBFS y los datos de conexion.

## Menu

Despues de instalar:

```bash
hysteria-menu
```

Permite cambiar OBFS, cambiar puerto/rango UDP, ver estado, reiniciar, iniciar/parar, consultar logs, reinstalar y desinstalar.

## Crear usuario

```bash
adduser cliente1
```

El cliente usa:

```text
cliente1:SU_CONTRASEÑA
```

### Expiracion individual del usuario

Ejemplo para hacer vencer una cuenta:

```bash
chage -E 2026-12-31 cliente1
```

Sin expiracion de la cuenta:

```bash
chage -E -1 cliente1
```

Esto es independiente del autenticador: **authSSH no tiene fecha de caducidad propia**.

## Diagnostico

```bash
systemctl status hysteria-v1-auth
journalctl -u hysteria-v1-auth -f
cat /opt/hysteria-v1-auth/data.txt
```

Comprobar puerto real:

```bash
ss -lunp | grep 36712
```

## Firewall

Si UFW esta activo:

```bash
ufw allow 10000:65000/udp
```

Si el proveedor del VPS tiene firewall externo, abre tambien UDP `10000-65000`.

## Desinstalar

Desde el menu o directamente:

```bash
wget -qO uninstall.sh https://raw.githubusercontent.com/teamhz/UDPHysteriaV1_Ssh/main/uninstall.sh && chmod +x uninstall.sh && ./uninstall.sh
```

Los usuarios Linux no se eliminan.

## Archivos

```text
.
├── install.sh
├── uninstall.sh
├── hysteria-menu.sh
├── README.md
└── auth/
    ├── main.go
    └── go.mod
```

## Nota

Hysteria v1 es una version anterior del proyecto Hysteria. Este repositorio la mantiene porque algunos clientes y aplicaciones aun dependen especificamente de Hysteria v1.
