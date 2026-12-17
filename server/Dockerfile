FROM node:24-alpine
WORKDIR /app
COPY package.json *.mjs ./
RUN mkdir /data && chown node /data
USER node
ENV DATA=/data PORT=8080
VOLUME /data
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s CMD wget -qO- http://127.0.0.1:${PORT:-8080}/health || exit 1
CMD ["node", "--disable-warning=ExperimentalWarning", "server.mjs"]
