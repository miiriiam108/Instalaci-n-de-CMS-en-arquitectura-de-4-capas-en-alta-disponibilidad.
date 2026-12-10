#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

# Cargar .env si existe y no vienen exportadas las variables
if [ -f /vagrant/.env ]; then
  set -a
  # shellcheck disable=SC1091
  source /vagrant/.env
  set +a
fi

NOMBRE="${NOMBRE_ALUMNO:-Miriam}"
NET_PREFIX="${NET_PREFIX:-10.10.20}"
IP_HAPROXY="${IP_HAPROXY:-${NET_PREFIX}.20}"
IP_DB1="${IP_DB1:-${NET_PREFIX}.21}"
IP_DB2="${IP_DB2:-${NET_PREFIX}.22}"
IP_DB3="${IP_DB3:-${NET_PREFIX}.23}"

DB_NODE_ROLE="${DB_NODE_ROLE:-bootstrap}"
DB_NODE_IP="${DB_NODE_IP:-${IP_DB1}}"
DB_NODE_NAME="${DB_NODE_NAME:-serverdatos${NOMBRE}}"

DB_NAME="${DB_NAME:-wordpress}"
DB_USER="${DB_USER:-wpuser}"
DB_PASS="${DB_PASS:8888}"
DB_ROOT_PASS="${DB_ROOT_PASS:-8888}"
GALERA_CLUSTER_NAME="${GALERA_CLUSTER_NAME:-galera_wp_cluster}"

CLUSTER_ADDRESS="gcomm://${IP_DB1},${IP_DB2},${IP_DB3}"

echo "[$(date '+%F %T')] Aprovisionando nodo Galera: ${DB_NODE_NAME} (${DB_NODE_IP}) - rol: ${DB_NODE_ROLE}"

apt-get update -qq
apt-get install -y -qq mariadb-server galera-4 rsync curl

# Asegurar que el servicio no arranque antes de escribir la configuración Galera
systemctl stop mariadb || true

# Configurar bind-address solo en la IP de la red interna
cat <<EOF > /etc/mysql/mariadb.conf.d/60-bind-internal.cnf
[mysqld]
bind-address = ${DB_NODE_IP}
EOF

# Configurar Galera Cluster
cat <<EOF > /etc/mysql/mariadb.conf.d/99-galera.cnf
[mysqld]
binlog_format = ROW
default_storage_engine = InnoDB
innodb_autoinc_lock_mode = 2
bind-address = ${DB_NODE_IP}

wsrep_on = ON
wsrep_provider = /usr/lib/galera/libgalera_smm.so
wsrep_cluster_name = "${GALERA_CLUSTER_NAME}"
wsrep_cluster_address = "${CLUSTER_ADDRESS}"
wsrep_node_address = "${DB_NODE_IP}"
wsrep_node_name = "${DB_NODE_NAME}"
wsrep_sst_method = rsync
EOF

# Determinar cómo arrancar o reiniciar MariaDB/Galera de forma idempotente
if [ "${DB_NODE_ROLE}" = "bootstrap" ]; then
  # Comprobar si ya hay un clúster activo en otro nodo o si este ya está corriendo
  if systemctl is-active --quiet mariadb; then
    systemctl restart mariadb
  else
    galera_new_cluster
  fi
else
  # Esperar brevemente a que el nodo bootstrap esté escuchando el puerto 4567 de Galera
  for _ in $(seq 1 30); do
    if timeout 1 bash -c "</dev/tcp/${IP_DB1}/4567" 2>/dev/null; then
      break
    fi
    sleep 2
  done
  systemctl restart mariadb || systemctl start mariadb
fi

# Esperar a que MariaDB acepte conexiones locales
for _ in $(seq 1 30); do
  if mysqladmin ping --silent 2>/dev/null; then
    break
  fi
  sleep 2
done

# Configurar root y base de datos/usuario de WordPress solo desde HAProxy
# Nota: en Debian 12 MariaDB usa unix_socket para root en localhost si no se especifica contraseña
mysql -u root <<SQL
ALTER USER IF EXISTS 'root'@'localhost' IDENTIFIED VIA mysql_native_password USING PASSWORD('${DB_ROOT_PASS}');
CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

-- Eliminar cualquier acceso previo de DB_USER desde otras IPs para garantizar que solo entra vía HAProxy
DELETE FROM mysql.user WHERE User='${DB_USER}' AND Host!='${IP_HAPROXY}';
CREATE USER IF NOT EXISTS '${DB_USER}'@'${IP_HAPROXY}' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'${IP_HAPROXY}' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'${IP_HAPROXY}';

FLUSH PRIVILEGES;
SQL

echo "[$(date '+%F %T')] Nodo ${DB_NODE_NAME} listo."
