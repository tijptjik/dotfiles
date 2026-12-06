# Preserve the released application assets while replacing its affected NGINX.
FROM ghcr.io/jeffvli/feishin@sha256:6c75a4d3b99065ac245e2eb2b693fde3e5f2a6fe41c9e255da4fcb8948071965 AS application
FROM nginx:1.30.7-alpine@sha256:caf4e1e032a20f9c3c5e28fc7f25ffd768ad8677b4975c54193075997b3a97e3
COPY --from=application /usr/share/nginx/html/ /usr/share/nginx/html/
COPY --from=application /etc/nginx/templates/ /etc/nginx/templates/
ENV PUBLIC_PATH=/
EXPOSE 9180
