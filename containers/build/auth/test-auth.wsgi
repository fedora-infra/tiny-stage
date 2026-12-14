import os

os.environ["KRB5CCNAME"] = "/tmp/krb5cc-httpd"
os.environ["GSS_USE_PROXY"] = "yes"
os.environ["TESTAUTH_SETTINGS"] = "/conf/test-auth.conf.py"
os.environ["OIDC_CLIENT_SECRETS"] = "/conf/test-auth.client_secrets.json"
os.environ["REQUESTS_CA_BUNDLE"] = "/etc/ipa/ca.crt"
os.environ["SSL_CERT_FILE"] = "/etc/ipa/ca.crt"

from test_auth import application
