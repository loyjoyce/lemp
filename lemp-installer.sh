#!/bin/bash

# LEMP Stack Installation Script - Working Version
# Date: 2025-08-30
# User: loyjoyce

set -e  # Exit on any error

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Logging functions
log() {
    echo -e "${GREEN}[$(date +'%Y-%m-%d %H:%M:%S')] $1${NC}"
}

error() {
    echo -e "${RED}[ERROR] $1${NC}"
    exit 1
}

warning() {
    echo -e "${YELLOW}[WARNING] $1${NC}"
}

info() {
    echo -e "${BLUE}[INFO] $1${NC}"
}

# Check if running as root
check_user() {
    if [[ $EUID -eq 0 ]]; then
        warning "Running as root user."
        CREDENTIAL_PATH="/root"
    else
        info "Running as regular user: $USER"
        CREDENTIAL_PATH="$HOME"
    fi
    log "Credentials will be saved to: $CREDENTIAL_PATH"
}

# Detect OS
detect_os() {
    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        OS_NAME=$NAME
        OS_VERSION=$VERSION_ID
        log "Detected OS: $OS_NAME $OS_VERSION"
    else
        error "Cannot detect OS. This script supports Ubuntu/Debian systems."
    fi
}

# Update system
update_system() {
    log "Updating system packages..."
    export DEBIAN_FRONTEND=noninteractive
    apt update -y
    apt upgrade -y
    apt install -y curl wget gnupg2 software-properties-common apt-transport-https ca-certificates lsb-release openssl
    log "System packages updated successfully"
}

# Install Nginx
install_nginx() {
    log "Installing Nginx..."
    apt install -y nginx
    systemctl start nginx
    systemctl enable nginx
    
    # Check if ufw is available and configure
    if command -v ufw &> /dev/null; then
        ufw allow 'Nginx Full' 2>/dev/null || true
    fi
    
    log "Nginx installed and started successfully"
}

# Install PHP 8.3
install_php() {
    log "Installing PHP 8.3..."
    
    # Add PHP repository
    add-apt-repository -y ppa:ondrej/php
    apt update -y
    
    # Install PHP 8.3 and extensions
    apt install -y \
        php8.3-fpm \
        php8.3-mysql \
        php8.3-curl \
        php8.3-gd \
        php8.3-mbstring \
        php8.3-xml \
        php8.3-xmlrpc \
        php8.3-soap \
        php8.3-intl \
        php8.3-zip \
        php8.3-cli \
        php8.3-common \
        php8.3-opcache \
        php8.3-readline \
        php8.3-bcmath \
        php8.3-bz2 \
        php8.3-dev
    
    # Start and enable PHP-FPM
    systemctl start php8.3-fpm
    systemctl enable php8.3-fpm
    
    # Configure PHP settings
    PHP_INI="/etc/php/8.3/fpm/php.ini"
    sed -i 's/;cgi.fix_pathinfo=1/cgi.fix_pathinfo=0/' "$PHP_INI"
    sed -i 's/upload_max_filesize = 2M/upload_max_filesize = 100M/' "$PHP_INI"
    sed -i 's/post_max_size = 8M/post_max_size = 100M/' "$PHP_INI"
    sed -i 's/max_execution_time = 30/max_execution_time = 300/' "$PHP_INI"
    sed -i 's/;max_input_vars = 1000/max_input_vars = 3000/' "$PHP_INI"
    
    systemctl restart php8.3-fpm
    
    log "PHP 8.3 installed and configured successfully"
}

# Install MariaDB
install_mariadb() {
    log "Installing MariaDB..."
    
    # Install MariaDB
    export DEBIAN_FRONTEND=noninteractive
    apt install -y mariadb-server mariadb-client
    
    # Start and enable MariaDB
    systemctl start mariadb
    systemctl enable mariadb
    
    log "Securing MariaDB installation..."
    
    # Generate secure root password
    DB_ROOT_PASSWORD=$(openssl rand -base64 32)
    
    # Secure MariaDB installation
    mysql --user=root <<EOF
UPDATE mysql.user SET authentication_string = PASSWORD('$DB_ROOT_PASSWORD') WHERE User = 'root' AND Host = 'localhost';
DELETE FROM mysql.user WHERE User='';
DELETE FROM mysql.user WHERE User='root' AND Host NOT IN ('localhost', '127.0.0.1', '::1');
DROP DATABASE IF EXISTS test;
DELETE FROM mysql.db WHERE Db='test' OR Db='test\\_%';
FLUSH PRIVILEGES;
EOF
    
    # Save credentials
    CRED_FILE="$CREDENTIAL_PATH/mariadb_credentials.txt"
    cat > "$CRED_FILE" <<EOF
=== MariaDB Credentials ===
MariaDB Root Password: $DB_ROOT_PASSWORD
Host: localhost
Port: 3306
Date: $(date)
EOF
    
    chmod 600 "$CRED_FILE"
    
    # Copy to loyjoyce home if running as root
    if [[ $EUID -eq 0 && -d /home/loyjoyce ]]; then
        cp "$CRED_FILE" /home/loyjoyce/
        chown loyjoyce:loyjoyce /home/loyjoyce/mariadb_credentials.txt 2>/dev/null || true
    fi
    
    log "MariaDB installed and secured successfully"
}

# Install phpMyAdmin
install_phpmyadmin() {
    log "Installing phpMyAdmin..."
    
    # Create directory
    mkdir -p /var/www/phpmyadmin
    
    # Get latest version
    cd /tmp
    LATEST_VERSION=$(curl -s https://api.github.com/repos/phpmyadmin/phpmyadmin/releases/latest | grep '"tag_name":' | cut -d'"' -f4)
    
    if [[ -z "$LATEST_VERSION" ]]; then
        warning "Could not get latest phpMyAdmin version, using fallback"
        LATEST_VERSION="5.2.1"
    fi
    
    log "Downloading phpMyAdmin version: $LATEST_VERSION"
    
    # Download and extract
    wget -q "https://files.phpmyadmin.net/phpMyAdmin/${LATEST_VERSION}/phpMyAdmin-${LATEST_VERSION}-all-languages.tar.gz" -O phpmyadmin.tar.gz
    tar -xzf phpmyadmin.tar.gz --strip-components=1 -C /var/www/phpmyadmin/
    
    # Configure phpMyAdmin
    cp /var/www/phpmyadmin/config.sample.inc.php /var/www/phpmyadmin/config.inc.php
    
    # Generate blowfish secret
    BLOWFISH_SECRET=$(openssl rand -base64 32)
    sed -i "s/\$cfg\['blowfish_secret'\] = '';/\$cfg['blowfish_secret'] = '$BLOWFISH_SECRET';/" /var/www/phpmyadmin/config.inc.php
    
    # Create temp directory
    mkdir -p /var/www/phpmyadmin/tmp
    
    # Set permissions
    chown -R www-data:www-data /var/www/phpmyadmin
    chmod -R 755 /var/www/phpmyadmin
    chmod 777 /var/www/phpmyadmin/tmp
    
    # Add temp directory config
    echo "\$cfg['TempDir'] = '/var/www/phpmyadmin/tmp';" >> /var/www/phpmyadmin/config.inc.php
    
    # Clean up
    rm -f /tmp/phpmyadmin.tar.gz
    
    log "phpMyAdmin installed successfully"
}

# Configure Nginx
configure_nginx() {
    log "Configuring Nginx..."
    
    # Backup default config
    cp /etc/nginx/sites-available/default /etc/nginx/sites-available/default.backup
    
    # Create new configuration
    cat > /etc/nginx/sites-available/default <<'EOF'
server {
    listen 80 default_server;
    listen [::]:80 default_server;

    root /var/www/html;
    index index.php index.html index.htm;

    server_name _;

    location / {
        try_files $uri $uri/ =404;
    }

    location ~ \.php$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/var/run/php/php8.3-fpm.sock;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        include fastcgi_params;
    }

    location ~ /\.ht {
        deny all;
    }
}

server {
    listen 8080;
    server_name _;

    root /var/www/phpmyadmin;
    index index.php;

    access_log /var/log/nginx/phpmyadmin.access.log;
    error_log /var/log/nginx/phpmyadmin.error.log;

    location / {
        try_files $uri $uri/ =404;
    }

    location ~ \.php$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/var/run/php/php8.3-fpm.sock;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        include fastcgi_params;
    }

    location ~ /\.ht {
        deny all;
    }

    location ~ /(setup|libraries|templates|locale)/ {
        deny all;
    }
}
EOF
    
    # Test configuration
    nginx -t
    systemctl restart nginx
    
    log "Nginx configured successfully"
}

# Create test files
create_test_files() {
    log "Creating test files..."
    
    # PHP info file
    cat > /var/www/html/info.php <<'EOF'
<?php
phpinfo();
?>
EOF

    # Test file
    cat > /var/www/html/test.php <<'EOF'
<?php
echo "<h1>LEMP Stack Test Page</h1>";
echo "<p><strong>PHP Version:</strong> " . phpversion() . "</p>";
echo "<p><strong>Server:</strong> " . $_SERVER['SERVER_SOFTWARE'] . "</p>";
echo "<p><strong>Document Root:</strong> " . $_SERVER['DOCUMENT_ROOT'] . "</p>";

// Test database connection
$credentials_file = '/root/mariadb_credentials.txt';
if (!file_exists($credentials_file) && file_exists('/home/loyjoyce/mariadb_credentials.txt')) {
    $credentials_file = '/home/loyjoyce/mariadb_credentials.txt';
}

if (file_exists($credentials_file)) {
    $content = file_get_contents($credentials_file);
    if (preg_match('/MariaDB Root Password: (.+)/', $content, $matches)) {
        $password = trim($matches[1]);
        try {
            $pdo = new PDO('mysql:host=localhost', 'root', $password);
            echo "<p><strong>Database Connection:</strong> <span style='color: green;'>✓ Success</span></p>";
        } catch(PDOException $e) {
            echo "<p><strong>Database Connection:</strong> <span style='color: red;'>✗ Failed</span></p>";
        }
    }
} else {
    echo "<p><strong>Database Connection:</strong> <span style='color: orange;'>? Credentials not found</span></p>";
}

echo "<hr>";
echo "<p><a href='/info.php' target='_blank'>📋 PHP Info</a></p>";
echo "<p><a href=':8080' target='_blank'>🗄️ phpMyAdmin</a></p>";
echo "<p><strong>Server IP:</strong> " . $_SERVER['SERVER_ADDR'] . "</p>";
?>
EOF

    chown www-data:www-data /var/www/html/*.php
    
    log "Test files created successfully"
}

# Create phpMyAdmin user
create_phpmyadmin_user() {
    log "Creating phpMyAdmin database user..."
    
    # Get root password
    CRED_FILE="$CREDENTIAL_PATH/mariadb_credentials.txt"
    DB_ROOT_PASSWORD=$(grep "MariaDB Root Password:" "$CRED_FILE" | cut -d' ' -f4-)
    
    # Generate phpMyAdmin password
    PMA_PASSWORD=$(openssl rand -base64 16)
    
    # Create user
    mysql -u root -p"$DB_ROOT_PASSWORD" <<EOF
CREATE USER IF NOT EXISTS 'phpmyadmin'@'localhost' IDENTIFIED BY '$PMA_PASSWORD';
GRANT ALL PRIVILEGES ON *.* TO 'phpmyadmin'@'localhost' WITH GRANT OPTION;
FLUSH PRIVILEGES;
EOF
    
    # Save credentials
    cat >> "$CRED_FILE" <<EOF

=== phpMyAdmin Credentials ===
Username: phpmyadmin
Password: $PMA_PASSWORD
URL: http://your-server-ip:8080
EOF
    
    # Copy to loyjoyce home if running as root
    if [[ $EUID -eq 0 && -d /home/loyjoyce ]]; then
        cp "$CRED_FILE" /home/loyjoyce/
        chown loyjoyce:loyjoyce /home/loyjoyce/mariadb_credentials.txt 2>/dev/null || true
    fi
    
    log "phpMyAdmin user created successfully"
}

# Display final information
display_info() {
    clear
    echo -e "${GREEN}"
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║                   LEMP STACK INSTALLATION                    ║"
    echo "║                      COMPLETED SUCCESSFULLY!                 ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo -e "${NC}"
    echo
    
    # Get server IP
    SERVER_IP=$(hostname -I | awk '{print $1}')
    
    info "=== INSTALLATION SUMMARY ==="
    echo "✅ Nginx: Installed and running"
    echo "✅ PHP 8.3: Installed with PHP-FPM"
    echo "✅ MariaDB: Installed and secured"
    echo "✅ phpMyAdmin: Installed and configured"
    echo
    
    info "=== ACCESS INFORMATION ==="
    echo "🌐 Main website: http://$SERVER_IP/"
    echo "🧪 Test page: http://$SERVER_IP/test.php"
    echo "📋 PHP Info: http://$SERVER_IP/info.php"
    echo "🗄️ phpMyAdmin: http://$SERVER_IP:8080/"
    echo
    
    info "=== CREDENTIALS ==="
    echo "📁 Database credentials: $CREDENTIAL_PATH/mariadb_credentials.txt"
    if [[ $EUID -eq 0 && -d /home/loyjoyce ]]; then
        echo "📁 Also copied to: /home/loyjoyce/mariadb_credentials.txt"
    fi
    echo
    
    info "=== SERVICE STATUS ==="
    systemctl is-active nginx >/dev/null && echo "✅ Nginx: Running" || echo "❌ Nginx: Not running"
    systemctl is-active php8.3-fpm >/dev/null && echo "✅ PHP-FPM: Running" || echo "❌ PHP-FPM: Not running"
    systemctl is-active mariadb >/dev/null && echo "✅ MariaDB: Running" || echo "❌ MariaDB: Not running"
    echo
    
    warning "IMPORTANT SECURITY NOTES:"
    echo "🔒 Change default database passwords before going live"
    echo "🔒 Remove test files in production environments"
    echo "🔒 Configure SSL certificates for production use"
    echo "🔒 Configure firewall rules appropriately"
    echo
    
    log "LEMP Stack installation completed successfully!"
    log "You can now start deploying your websites!"
}

# Main execution function
main() {
    echo -e "${BLUE}"
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║              LEMP STACK INSTALLER STARTING                   ║"
    echo "║         Linux + Nginx + MariaDB + PHP 8.3 + phpMyAdmin      ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo -e "${NC}"
    echo
    
    log "Starting LEMP Stack installation..."
    
    check_user
    detect_os
    update_system
    install_nginx
    install_php
    install_mariadb
    install_phpmyadmin
    configure_nginx
    create_test_files
    create_phpmyadmin_user
    display_info
}

# Run the installation
main "$@"