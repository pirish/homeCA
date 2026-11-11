apiVersion: v1
kind: Secret
metadata:
  name: __SECRET_NAME__
  namespace: __SECRET_NAMESPACE__
type: kubernetes.io/tls
data:
  tls.crt: __TLS_CRT_B64__
  tls.key: __TLS_KEY_B64__
  ca.crt: __CA_CRT_B64__
---
apiVersion: cert-manager.io/v1
kind: __ISSUER_KIND__
metadata:
  name: __ISSUER_NAME__
__ISSUER_NAMESPACE_LINE__spec:
  ca:
    secretName: __SECRET_NAME__
