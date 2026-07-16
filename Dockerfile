FROM nginx:stable
# Run `flutter build web --release` before building this image.
COPY ./build/web /usr/share/nginx/html
# Why templates/ and not conf.d/ directly:
# On startup the nginx image runs every /etc/nginx/templates/*.template through
# envsubst (substituting env vars like ${OLLAMA_API_KEY} from docker-compose),
# then writes the result to /etc/nginx/conf.d/ with the .template suffix removed
# (default.conf.template -> default.conf). Files placed straight into conf.d/ are
# used verbatim with NO substitution, so ${OLLAMA_API_KEY} would stay literal and
# the /ollama auth key would never be filled in. See nginx.conf.template.
COPY ./web-deploy-helper/nginx.conf.template /etc/nginx/templates/default.conf.template
EXPOSE 80
CMD ["nginx", "-g", "daemon off;"]
