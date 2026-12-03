# Week 2 Lab Notes – Ubuntu Server VM Installation

## 1. Create New VM

I opened VirtualBox and clicked New to start building the virtual machine. I named it `Ubuntu-Server`, set the type to Linux, and left the distribution on Ubuntu.

![Creating New VM](Screenshots/creating-new-vm.jpg)

## 2. Allocate Resources

Under Settings, then System, I set the base memory and CPU count for the VM.

- RAM: 2048 MB
- CPU: 2 Cores

![Resource Allocation Screen](Screenshots/resource-allocation-screen.jpg)

## 3. Create Virtual Hard Disk

I created a new virtual hard disk with the following settings.

- Disk type: VDI (VirtualBox Disk Image)
- Storage: Dynamically allocated
- Size: 30 GB

![Virtual Hard Disk Screen](Screenshots/virtual-hard-disk-screen.jpg)

## 4. Attach ISO

I went to Settings, then Storage, selected the empty optical drive, and attached `ubuntu-22.04.5-live-server-amd64.iso`, downloaded from `releases.ubuntu.com/22.04/` under the server section.

![Selecting Ubuntu Server ISO](Screenshots/selecting-ubuntu-iso.png)

## 5. Start VM & Install Ubuntu

I clicked Start, and the VM booted into the GRUB menu from the ISO. I left the highlighted option, "Try or Install Ubuntu Server," selected and pressed Enter.

![GRUB Boot Menu](Screenshots/grub-boot-menu.jpg)

On the language selection screen, I picked English.

![Language Selection Screen](Screenshots/language-selection-screen.jpg)

On the Profile Setup screen I filled in my name, the server name, and a username and password. The installer would not accept the plain username `admin`, so I used `admin_aran` instead to get past its validation.

- Username: `admin_aran`
- Password: `P@ssw0rd123`

![Profile Setup Screen](Screenshots/profile-setup-screen.jpg)

On the SSH configuration screen, I checked "Install OpenSSH server" so it would be available for later labs, and left "Allow password authentication over SSH" checked since I'm using a username and password instead of a key.

![SSH Configuration Screen](Screenshots/ssh-configuration-screen.jpg)

Once the installer finished, it showed the "Installation complete!" banner and a Reboot Now option, which I selected, and the VM rebooted into the installed system without issues.

![Installation Complete Screen](Screenshots/installation-complete-screen.jpg)

The VM booted to the login prompt, and I logged in with `admin_aran` and the password I set during Profile Setup.

![Successful Ubuntu Server Login](Screenshots/ubuntu-server-login.jpg)

## 6. Enable Network

I went to Settings, then Network, and set Adapter 1 to NAT. I picked NAT over Bridged since the lab guide didn't specify one, and NAT keeps the VM off the campus network directly while still giving it internet access through the host.

![Network Configuration Screen](Screenshots/network-configuration-screen.jpg)

## 7. Take a Snapshot

Once the login was confirmed working, I took a snapshot labeled `Clean Install – Ubuntu Server` to preserve this state before making further changes in future labs.

![Ubuntu Server Snapshot](Screenshots/ubuntu-server-snapshot.jpg)
