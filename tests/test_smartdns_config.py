import pathlib
import re
import struct
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SCRIPT = (ROOT / "dns-unlock.sh").read_text(encoding="utf-8")
HELPER = SCRIPT.split("smartdns_prepare() {",1)[1].split("<<'PY'\n",1)[1].split("\nPY\n",1)[0]
DEFAULT = ROOT / "smartdns.conf"
FULL = ROOT / "smartdns.conf.sg"

def domains(path):
    return set(re.findall(r"^nameserver\s+/([^/]+)/\S+",path.read_text(),re.M))

class ConfigTests(unittest.TestCase):
    def candidate(self, template=DEFAULT, existing="-", hk="", sg="", mode="install", ok=True):
        with tempfile.TemporaryDirectory() as td:
            out = pathlib.Path(td)/"out.conf"
            result = subprocess.run([sys.executable,"-c",HELPER,str(template),str(existing),str(out),hk,sg,mode],capture_output=True,text=True)
            if not ok:
                self.assertNotEqual(result.returncode,0)
                self.assertFalse(out.exists())
                return ""
            self.assertEqual(result.returncode,0,result.stderr)
            return out.read_text()

    def test_shell_syntax(self):
        subprocess.run(["bash","-n",str(ROOT/"dns-unlock.sh")],check=True)
    def test_counts_and_new_rules(self):
        self.assertEqual(len(domains(DEFAULT)),186)
        self.assertEqual(len(domains(FULL)),596)
        for path in (DEFAULT,FULL):
            self.assertIn("geminiweb-pa.clients6.google.com",domains(path))
            self.assertIn("webchannel-alkalimakersuite-pa.clients6.google.com",domains(path))
            self.assertIn("bind 127.0.0.1:53",path.read_text())
    def test_new_dual_stack(self):
        text=self.candidate(hk="192.0.2.10, 2001:db8::10",sg="2001:db8::20")
        self.assertIn("server 192.0.2.10 -group hk",text)
        self.assertIn("server [2001:db8::10]:53 -group hk",text)
        self.assertIn("server [2001:db8::20]:53 -group sg",text)
        self.assertNotIn("157.20.104.47 -group sg",text)
    def test_preserve_custom_on_full_update(self):
        with tempfile.TemporaryDirectory() as td:
            old=pathlib.Path(td)/"old.conf"
            old.write_text(self.candidate(hk="192.0.2.42",sg="2001:db8::42")+"\nnameserver /example.org/hk\n")
            out=self.candidate(FULL,old,mode="full")
            self.assertIn("server [2001:db8::42]:53 -group sg",out)
            self.assertIn("nameserver /example.org/hk",out)
            self.assertEqual(out.count("nameserver /example.org/hk"),1)
            self.assertTrue(domains(FULL).issubset(set(re.findall(r"^nameserver\s+/([^/]+)/\S+",out,re.M))))
            only=self.candidate(DEFAULT,old,sg="192.0.2.43",mode="upstream")
            self.assertIn("server 192.0.2.43 -group sg",only)
            self.assertIn("server 192.0.2.42 -group hk",only)
            self.assertEqual(domains(old),set(re.findall(r"^nameserver\s+/([^/]+)/\S+",only,re.M)))
    def test_bad_addresses(self):
        for invalid in ("999.2.3.4","2001:db8::/64","127.0.0.1","::1","0.0.0.0","ff02::1","fe80::1%eth0","1.1.1.1;touch"):
            with self.subTest(invalid=invalid):
                self.candidate(hk=invalid,ok=False)
    def test_elf_architecture(self):
        helper = SCRIPT.split("validate_smartdns_deb() (",1)[1].split("<<'PY'\n",1)[1].split("\nPY\n",1)[0]
        with tempfile.TemporaryDirectory() as td:
            path = pathlib.Path(td)/"smartdns"
            for klass,endian,machine,arch,ok in [(2,1,62,"amd64",True),(2,1,183,"arm64",True),(2,1,183,"amd64",False),(1,2,8,"mips",True),(1,2,8,"mipsel",False)]:
                header=bytearray(64)
                header[:4]=b"\x7fELF"
                header[4:6]=bytes((klass,endian))
                struct.pack_into("<H" if endian==1 else ">H",header,18,machine)
                path.write_bytes(header)
                result=subprocess.run([sys.executable,"-c",helper,str(path),arch],capture_output=True,text=True)
                self.assertEqual(result.returncode==0,ok,result.stderr)

    def test_bad_template(self):
        with tempfile.TemporaryDirectory() as td:
            path=pathlib.Path(td)/"bad.conf"
            path.write_text("<html>Error</html>")
            self.candidate(path,ok=False)

if __name__=="__main__":
    unittest.main()
