# Use php-fpm image
FROM mediawiki:1.47.2-fpm

# Install packages
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
    cron \
    bash \
    curl \
    lua5.1-dev \
    nginx \
    supervisor \
    unzip \
    && \
    chown -Rf www-data:www-data /var/lib/nginx

# Install extra php extensions
RUN pecl install luasandbox; \
	docker-php-ext-enable \
		luasandbox \
	; \
    rm -r /tmp/pear

# Install composer
RUN curl -sS https://getcomposer.org/installer | php -- --install-dir=/usr/local/bin --filename=composer
COPY config/var/www/html/composer.local.json /var/www/html

# Install scripts and run extension installer
COPY scripts /scripts
RUN chmod -R +x /scripts/; \
    /bin/bash /scripts/extensionInstaller.sh && \
    rm /scripts/extensionInstaller.sh && \
    chown -Rf www-data:www-data /scripts

# Copy all configuration values to their respective directories
COPY config /
COPY LocalSettings.php /var/www/html/LocalSettings.php

# Set file permissions
RUN chmod -R 644 /etc/cron.d

# Goes through nginx, PHP and the database. The long start period covers the sitemap build on start
HEALTHCHECK --interval=1m --timeout=10s --start-period=5m --retries=3 \
    CMD curl -fsS -o /dev/null "http://127.0.0.1/api.php?action=query&meta=siteinfo&format=json" || exit 1

CMD ["/scripts/entrypoint.sh"]
