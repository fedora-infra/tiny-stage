import os

os.environ["KRB5CCNAME"] = "/tmp/krb5cc-httpd"

from fasjson.web.app import create_app

application = create_app()
