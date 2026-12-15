import os

os.environ["KRB5CCNAME"] = "/tmp/krb5cc-httpd"
os.environ["GSS_USE_PROXY"] = "yes"
os.environ["NOGGIN_CONFIG_PATH"] = "/conf/noggin.cfg"

from noggin.app import create_app

application = create_app()
