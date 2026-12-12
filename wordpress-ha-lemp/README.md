# Instalaci-n-de-CMS-en-arquitectura-de-4-capas-en-alta-disponibilidad.

## Índice

- [Introducción](#introducción)
  - [Esquema de la infraestructura](#esquema-de-la-infraestructura)
  - [Direccionamiento IP y recursos utilizados](#direccionamiento-ip-y-recursos-utilizados)
  - [Entorno, variables de configuración y definición en Vagrant](#entorno-variables-de-configuración-y-definición-en-vagrant)
- [Clúster MariaDB Galera (Capa 4)](#clúster-mariadb-galera-capa-4)
- [Cómo volver a arrancar el clúster Galera después de apagar todas las máquinas](#cómo-volver-a-arrancar-el-clúster-galera-después-de-apagar-todas-las-máquinas)
- [Screencast](#screencast)


## Introducción

Este proyecto consiste en desplegar el sistema de gestión de contenidos WordPress sobre una arquitectura en alta disponibilidad (HA) de 4 capas basada en la pila LEMP (Linux, Nginx, MariaDB y PHP-FPM). Todo el entorno se despliega de forma automatizada en local mediante Vagrant y VirtualBox.

El objetivo principal es garantizar la continuidad del servicio web y la integridad de los datos ante fallos de nodos individuales:

- **Balanceo y exposición controlada**: solo la máquina balanceadora expone un puerto hacia el equipo anfitrión (`127.0.0.1:8080` mapeado al puerto `80` del balanceador). Las capas internas permanecen aisladas en la red interna `10.10.20.0/24` sin acceso directo desde el anfitrión.
- **Almacenamiento compartido y procesamiento PHP centralizado**: los archivos de WordPress residen en el servidor NFS y se montan en ambos servidores web, que delegan la ejecución de PHP al motor PHP-FPM mediante un socket TCP.
- **Base de datos replicada y balanceada**: la base de datos de WordPress se almacena en un clúster MariaDB Galera de tres nodos sincronizados y se consulta exclusivamente a través de HAProxy, que reparte las conexiones y retira automáticamente los nodos que dejen de responder.

### Esquema de la infraestructura

```text
[Equipo anfitrión: http://127.0.0.1:8080] ->[Capa 1: balanceadorMiriam (10.10.20.10)]

[balanceadorMiriam (10.10.20.10)] -> [Capa 2: serverweb1Miriam (10.10.20.11)]
[balanceadorMiriam (10.10.20.10)] -> [Capa 2: serverweb2Miriam (10.10.20.12)]

[serverweb1Miriam / serverweb2Miriam] -> (NFS /var/www/html y PHP-FPM TCP) -> [Capa 2: serverNFSMiriam (10.10.20.13)]
[serverweb1Miriam / serverweb2Miriam] -> (BD puerto 3306) -> [Capa 3: proxyBBDDMiriam (10.10.20.20)]

[proxyBBDDMiriam (10.10.20.20)] -> [Capa 4: serverdatosMiriam (10.10.20.21)]
[proxyBBDDMiriam (10.10.20.20)] -> [Capa 4: serverdatos2Miriam (10.10.20.22)]
[proxyBBDDMiriam (10.10.20.20)] -> [Capa 4: serverdatos3Miriam (10.10.20.23)]
```

### Direccionamiento IP y recursos utilizados

- **Capa 1 — `balanceadorMiriam`** -> IP `10.10.20.10` | RAM: 512 MB -> Balanceador HTTP con Nginx (puerto `80` mapeado al `8080` del anfitrión).
- **Capa 2 — `serverweb1Miriam`** -> IP `10.10.20.11` | RAM: 512 MB -> Servidor web Nginx que monta la carpeta por NFS y envía PHP a `serverNFSMiriam`.
- **Capa 2 — `serverweb2Miriam`** -> IP `10.10.20.12` | RAM: 512 MB -> Servidor web Nginx que monta la carpeta por NFS y envía PHP a `serverNFSMiriam`.
- **Capa 2 — `serverNFSMiriam`** -> IP `10.10.20.13` | RAM: 512 MB -> Servidor NFS (exportación con `root_squash`) y motor PHP-FPM escuchando por TCP.
- **Capa 3 — `proxyBBDDMiriam`** -> IP `10.10.20.20` | RAM: 512 MB -> Balanceador HAProxy para MariaDB (`3306`) con comprobación del estado de los nodos.
- **Capa 4 — `serverdatosMiriam`** -> IP `10.10.20.21` | RAM: 1024 MB (ajustable a 768 MB) -> Nodo 1 del clúster MariaDB Galera, escuchando solo en la red interna.
- **Capa 4 — `serverdatos2Miriam`** -> IP `10.10.20.22` | RAM: 1024 MB (ajustable a 768 MB) -> Nodo 2 del clúster MariaDB Galera, escuchando solo en la red interna.
- **Capa 4 — `serverdatos3Miriam`** -> IP `10.10.20.23` | RAM: 1024 MB (ajustable a 768 MB) -> Nodo 3 del clúster MariaDB Galera, escuchando solo en la red interna.

### Entorno, variables de configuración y definición en Vagrant

El despliegue se define mediante `Vagrantfile`, variables de entorno en `.env` (con plantilla en `.env.example`) y scripts de aprovisionamiento en `scripts/`. Esto permite levantar las 8 máquinas virtuales en la subred privada `10.10.20.0/24` y exponer el acceso web en `127.0.0.1:8080` sin repetir valores fijos en cada bloque.

#### Comandos de inspección ejecutados

```cmd
dir /b
type .env.example
findstr /n /C:"config.vm.define" /C:"forwarded_port" /C:"memory" Vagrantfile
```

#### Estructura de archivos y variables (`.env.example`)

Se centralizan en `.env.example` el sufijo de nombre (`Miriam`), la memoria de los nodos, la subred `10.10.20.0/24`, las IPs de cada máquina, el puerto `8080` hacia el anfitrión y los parámetros de MariaDB Galera (`wordpress`, `wpuser`, `galera_wp_cluster`). Separar `.env` (excluido por `.gitignore`) de `.env.example` evita subir contraseñas reales al repositorio.

![Estructura de archivos y variables en .env.example](img/vagrant-env.png)

![Definición de máquinas, memoria y forwarded_port en Vagrantfile](img/vagrant-file.png)

#### Definición de máquinas en `Vagrantfile`

Con `findstr` se comprueba cómo el `Vagrantfile` crea `balanceadorMiriam`, los nodos `serverweb`, `serverNFS`, `proxyBBDD` y los nodos de base de datos, asignando su memoria y mapeando el puerto `80` del balanceador a `127.0.0.1:8080`.

### Clúster MariaDB Galera (Capa 4)

Se comprueba desde `serverdatosMiriam` que el clúster Galera está operativo, con los tres nodos integrados, quórum activo y sincronización completa para aceptar tráfico de lectura y escritura.

#### Comandos ejecutados

```sql
SHOW STATUS LIKE 'wsrep_cluster_size';
SHOW STATUS LIKE 'wsrep_cluster_status';
SHOW STATUS LIKE 'wsrep_local_state_comment';
SHOW STATUS LIKE 'wsrep_ready';
```
![Estado del clúster MariaDB Galera](img/galera-estado.png)

- wsrep_cluster_size (3): confirma que los tres nodos del clúster (serverdatosMiriam, serverdatos2Miriam y serverdatos3Miriam) están conectados y participando.

- wsrep_cluster_status (Primary): indica que el clúster mantiene quórum válido y funciona como componente primario sin partición.

- wsrep_local_state_comment (Synced): muestra que el nodo está sincronizado con el resto y al día en la replicación.

- wsrep_ready (ON): certifica que el motor está listo para atender consultas SQL.

### Cómo volver a arrancar el clúster Galera después de apagar todas las máquinas

Cuando se apagan todas las máquinas virtuales del entorno (por ejemplo, con `vagrant halt` o al apagar el equipo anfitrión), **no se debe arrancar MariaDB a la vez en todos los nodos** ni confiar en que `vagrant up` sin argumentos inicie las máquinas si están configuradas con `autostart: false`. Además, si la interfaz de red interna (`eth1`, red `10.10.20.x`) no sube automáticamente tras el reinicio, Galera no podrá comunicar sus nodos por el puerto `4567` y los nodos secundarios fallarán por *timeout*.

El procedimiento completo y ordenado para volver a poner en marcha el clúster **MariaDB Galera** y el resto del stack es el siguiente:

#### 1. Levantar los nodos de base de datos y el proxy de base de datos
Como las máquinas tienen `autostart: false` en el `Vagrantfile`, se indican explícitamente los nombres de las VMs. Se levantan primero los tres nodos del clúster Galera (`serverdatosMiriam`, `serverdatos2Miriam`, `serverdatos3Miriam`) y `proxyBBDDMiriam`:

```sql
vagrant up serverdatosMiriam serverdatos2Miriam serverdatos3Miriam proxyBBDDMiriam

```
![Arranque de nodos de base de datos y proxyBBDDMiriam](img/01-vagrant-up-bd-y-proxy.png)

#### 2. Interfaz de red interna (eth1) en los tres nodos de base de datos
Tras reiniciar las VMs, comprueba que eth1 esté activa y tenga asignada su IP en la red 10.10.20.0/24. Si aparece sin IP, se activa y se le asigna su dirección IP antes de iniciar Galera.

```sql
vagrant ssh serverdatosMiriam -c "sudo ip link set eth1 up && sudo ip addr add 10.10.20.21/24 dev eth1 2>/dev/null || true && ip -br addr"
vagrant ssh serverdatos2Miriam -c "sudo ip link set eth1 up && sudo ip addr add 10.10.20.22/24 dev eth1 2>/dev/null || true && ip -br addr"
vagrant ssh serverdatos3Miriam -c "sudo ip link set eth1 up && sudo ip addr add 10.10.20.23/24 dev eth1 2>/dev/null || true && ip -br addr"
```
![Interfaz eth1 levantada con sus IPs en los tres nodos Galera](img/02-red-eth1-nodos-galera.png)

#### 3. Revisar /var/lib/mysql/grastate.dat y elegir el nodo de bootstrap
Se inspecciona /var/lib/mysql/grastate.dat en los tres nodos para ver cuál tiene safe_to_bootstrap: 1:

```sql
vagrant ssh serverdatosMiriam -c "sudo cat /var/lib/mysql/grastate.dat"
vagrant ssh serverdatos2Miriam -c "sudo cat /var/lib/mysql/grastate.dat"
vagrant ssh serverdatos3Miriam -c "sudo cat /var/lib/mysql/grastate.dat"
```

- serverdatosMiriam: safe_to_bootstrap: 1 (arranca primero con galera_new_cluster)

- serverdatos2Miriam: safe_to_bootstrap: 0 (arranca después con systemctl start mariadb)

- serverdatos3Miriam: safe_to_bootstrap: 0 (arranca después con systemctl start mariadb).

![Estado de grastate.dat en los tres nodos de base de datos](img/03-grastate-bootstrap-nodo1.png)


#### 4. Inicializar el clúster en el nodo bootstrap (galera_new_cluster)
Únicamente en el nodo elegido para iniciar el clúster (serverdatosMiriam) se ejecuta galera_new_cluster para crear un nuevo componente primario:

 ```sql
vagrant ssh serverdatosMiriam -c "sudo galera_new_cluster"
```

![Bootstrap inicial del clúster en serverdatosMiriam](img/04-galera-new-cluster-nodo1.png)

#### 5. Arrancar MariaDB en los otros dos nodos y verificar la sincronización
Una vez levantado el nodo bootstrap, se inicia el servicio mariadb de forma normal en serverdatos2Miriam y serverdatos3Miriam para que se unan al clúster:

```sql
vagrant ssh serverdatos2Miriam -c "sudo systemctl start mariadb"
vagrant ssh serverdatos3Miriam -c "sudo systemctl start mariadb"
```

![Arranque de MariaDB en serverdatos2Miriam y serverdatos3Miriam](img/05-start-mariadb-nodos-2-y-3.png)

A continuación se comprueba el estado wsrep en el clúster:

```sql
vagrant ssh serverdatosMiriam -c "sudo mariadb -e \"SHOW STATUS LIKE 'wsrep_cluster_size'; SHOW STATUS LIKE 'wsrep_cluster_status'; SHOW STATUS LIKE 'wsrep_ready';\""
```
![Clúster Galera sincronizado con 3 nodos en Primary](img/06-wsrep-cluster-size-3-primary.png)

#### 6. Levantar el resto de máquinas del stack y comprobar el servicio
Finalmente se arrancan las máquinas restantes y se verifica el estado general

```sql
vagrant up serverNFSMiriam serverweb1Miriam serverweb2Miriam balanceadorMiriam
vagrant status
```

![Arranque del resto de máquinas de la infraestructura](img/07-vagrant-up-resto-infraestructura.png)

![Todas las máquinas virtuales en estado running](img/08-vagrant-status-todas-running.png)

## Screencast

[Ver screencast: 4 capas en alta disponibilidad](img/screencast%204%20capas%20en%20alta%20disponibilidad.mp4)
